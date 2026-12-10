-- ProcessorPanelController.luau
-- The BillboardGui on a processing machine: what you hold, what it becomes, a progress bar, and the
-- PROCESS button.
--
-- Pressing PROCESS queues HALF of what the player holds. The server owns the maths, the spend and the
-- timing entirely; this asks and renders whatever it is told.
--
-- PANEL CONTRACT (Assets.GAME.Plot.<Coords>.<PanelName>.BillboardGui.Panel):
--   Title, Conversion.From.Amount, Conversion.To.Amount,
--   Progress.Fill, Progress.Remaining, Process.ActualButton
--
-- INSTANT FRAME, a SIBLING of Panel rather than a child of it:
--   BillboardGui.Instant { Title, Icon.Amount, Buy.TextLabel, Buy.RobuxIcon, Buy.ActualButton }
--
--   It sells a FIXED amount of the machine's output, set per machine in InstantProcessorsConfig.Amounts
--   and unrelated to the queue, the input or the player's inventory. A machine missing from that table
--   sells nothing and the frame stays hidden - that is how the Mine is excluded.
--
--   IT IS INSIDE THE BILLBOARD'S RECT, AND THAT IS DELIBERATE. The first version drew it outside, at
--   an x scale above 1, which needed no other change - but whether a GuiButton drawn outside a
--   BillboardGui's own rect receives input could not be established here by any means: synthetic
--   mouse input does not reach billboard content, and GetGuiObjectsAtPosition does not hit-test it
--   either (measured against an isolated control - it reports NO for a button plainly inside the
--   rect). This button opens a Robux prompt, so it was moved somewhere the behaviour is already
--   known rather than shipped on an assumption.
--
--   So the billboard is 10 studs wide instead of 6.5 and Panel is 0.65 of it - the panel's WORLD size
--   is exactly what it always was - with StudsOffset.X = 1.75 putting the panel back over the machine.
--   That offset is also what keeps the world hit part aligned, since it is centred on the adornee.
--
-- API:
--   ProcessorPanelController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local Shared = ReplicatedStorage:WaitForChild("Shared")
-- Shared, not client RIVET. Matches how ItemSpawnController and PowerController resolve it.
-- Burst effects have to ask for themselves - Emit fires even when Enabled is false - and they ask
-- HERE rather than PlayerSettings, because POTATO MODE forces Particles off without writing it.
local SettingsApplyController = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("SettingsApplyController"))

local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local InventoryClient = require(RivetClient:WaitForChild("Inventory"):WaitForChild("InventoryClient"))
local Notify = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("Notify"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local ProcessingConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("ProcessingConfig"))
local ConsoleActivateController = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("ConsoleActivateController"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local DisabledGradient = require(ClientRoot:WaitForChild("GAME"):WaitForChild("UI"):WaitForChild("DisabledGradient"))
local PurchaseController = require(RivetClient:WaitForChild("Commerce"):WaitForChild("PurchaseController"))
local InstantProcessorsConfig =
	require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("InstantProcessorsConfig"))

local ProcessorPanelController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local RequestRemote = nil
local StateRemote = nil
local PublicStateRemote = nil

-- EARLY LISTENER FOR OTHER PLAYERS' MACHINES (v3.9.360, live error 534x/day: "Remote event invocation
-- queue exhausted; did you forget to implement OnClientEvent?" on Processing.PublicProcessState).
--
-- The server FireAllClients this on every item any machine on the server converts. The real handler is
-- only connected inside Start, and GameBootstrap runs every Start in turn, waiting for each - so on a
-- busy server a joining client sat with no listener while hundreds of these arrived, and Roblox dropped
-- them with that error. Connected here instead, when this module is REQUIRED (before any Start runs),
-- keeping only the LATEST state per machine; Start replays those and takes over. Nothing is lost - the
-- latest state is all a foreign panel ever draws.
local EarlyPublicStates = {}
local EarlyPublicConnection = nil
task.spawn(function()
	local Communication = ReplicatedStorage:WaitForChild("Communication", 60)
	local Game = Communication and Communication:WaitForChild("GAME", 60)
	local Folder = Game and Game:WaitForChild("Processing", 60)
	local Remote = Folder and Folder:WaitForChild("PublicProcessState", 60)
	-- EarlyPublicStates is set to nil once Start has taken over; never connect after that.
	if Remote and EarlyPublicStates then
		EarlyPublicConnection = Remote.OnClientEvent:Connect(function(OwnerUserId, Coords, State)
			if EarlyPublicStates then
				EarlyPublicStates[tostring(OwnerUserId) .. "|" .. tostring(Coords)] = { OwnerUserId, Coords, State }
			end
		end)
	end
end)
local InstantRemote = nil

-- Coords -> { Panel, Entry, Remaining, Total }. Held is read live from the inventory rather than
-- stored, so the "you have" figure is right even when nothing is queued.
local Panels = {}

-- OTHER PEOPLE'S MACHINES (v3.9.24). OwnerUserId -> Coords -> { Remaining, Processed, ItemStart, Panel }.
--
-- A separate table from Panels rather than more rows in it, because the two are nothing like each
-- other: an entry in Panels is a machine this client can PRESS, with a bound click handler, a hit
-- part and a click detector. An entry here is a machine this client can only WATCH.
--
-- Keyed by user id rather than by plot name so a push can be filed the moment it arrives, without
-- waiting on the plot folder to exist; the sweep matches it up to a plot afterwards.
local Foreign = {}

local function GetForeign(OwnerUserId, Coords)
	local ForOwner = Foreign[OwnerUserId]
	if not ForOwner then
		ForOwner = {}
		Foreign[OwnerUserId] = ForOwner
	end

	local Entry = ForOwner[Coords]
	if not Entry then
		Entry = { Remaining = 0, Processed = 0 }
		ForOwner[Coords] = Entry
	end

	return Entry
end

-- ============================================================================================
-- WHERE A PANEL'S BILLBOARD HAS TO LIVE (v3.8.89). Read this before moving it back into the tile.
-- ============================================================================================
--
-- MEASURED, against a control built from pure defaults: a BillboardGui parented into WORKSPACE gives
-- its buttons NO mouse input whatsoever - not a click, not even a hover, GuiState never leaves Idle -
-- however its Active, AlwaysOnTop and InputSink are set, and whatever the adornee part's CanQuery is.
--
-- The SAME billboard parented into PLAYERGUI with Adornee pointing at the world part gets ordinary GUI
-- input: GuiState goes to Hover and Activated fires. One different parent, nothing else changed.
--
-- This is what the old note in BindPanel had actually run into when it concluded that world-space GUI
-- input "never reached this panel" and fell back to a ClickDetector. The conclusion was right about the
-- symptom and wrong about the cause, and the fallback is what Marc then reported as the real bug: a
-- ClickDetector is a raycast from the cursor to the part, so ANY model standing in front of the machine
-- eats the press.
--
-- So an owner's panel is MOVED into PlayerGui on bind. It draws in exactly the same place, because the
-- Adornee puts it back on the machine, and the entire authored panel travels with it - none of the look
-- is rebuilt in code. A VISITOR's panels are deliberately left in workspace: they are display-only by
-- design, so leaving them inert is the same rule the rest of this file already follows.
local PANEL_GUI_PREFIX = "_ProcessorPanel_"

-- EVERY CONNECTION A BIND MAKES, PER COORD, SO A REBIND CANNOT STACK THEM.
--
-- A rebind is legitimate - a rebuilt plot has to be picked up again - but the adopted billboard can
-- SURVIVE one, so connecting to its button a second time leaves two live handlers on one press. Two
-- click sounds, two batches queued off one click, and a queue that empties the player's whole stack
-- instead of the half a press is meant to take. Dropped and rebuilt rather than guarded with a
-- debounce, because each bind builds its own Activate closure with its own debounce and they would not
-- see each other.
local PanelConnections = {}

local function DropConnections(Coords)
	local List = PanelConnections[Coords]
	if not List then
		return
	end

	for _, Connection in ipairs(List) do
		pcall(function()
			Connection:Disconnect()
		end)
	end

	PanelConnections[Coords] = nil
end

-- The billboard for this machine, wherever it currently is: still authored inside the tile, or already
-- adopted into PlayerGui by an earlier bind.
--
-- Mine GATES THE PLAYERGUI LOOKUP, and it has to. The adopted name is keyed on the coord alone, so
-- visiting someone else's "0,1" would otherwise resolve to the local player's OWN sawmill panel and
-- start driving it from another island's tile.
-- VISITORS' ADOPTED COPIES are named per OWNER as well as per coord (v3.9.191), since every island has
-- its own "0,1" and the local player's own sawmill already holds _ProcessorPanel_0,1.
local FOREIGN_GUI_PREFIX = "_ForeignPanel_"

local function ForeignGuiName(OwnerUserId, Coords)
	return FOREIGN_GUI_PREFIX .. tostring(OwnerUserId) .. "_" .. tostring(Coords)
end

local function ResolveBillboard(Anchor, Coords, Mine, OwnerUserId)
	if Mine then
		local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		local Adopted = Gui and Gui:FindFirstChild(PANEL_GUI_PREFIX .. tostring(Coords))
		if Adopted and Adopted:IsA("BillboardGui") then
			-- A rebuilt plot leaves the old billboard adorning a destroyed part, where it draws nowhere
			-- and can never be recovered. Dropped so the freshly cloned tile's own one is adopted below.
			if Adopted.Adornee and Adopted.Adornee.Parent then
				return Adopted
			end

			Adopted:Destroy()
		end
	elseif OwnerUserId then
		-- Somebody else's machine that has been adopted so its INSTANT can be pressed - see AdoptForeign.
		local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		local Adopted = Gui and Gui:FindFirstChild(ForeignGuiName(OwnerUserId, Coords))
		if Adopted and Adopted:IsA("BillboardGui") then
			if Adopted.Adornee and Adopted.Adornee.Parent then
				return Adopted
			end
			Adopted:Destroy()
		end
	end

	return Anchor and Anchor:FindFirstChildOfClass("BillboardGui")
end

-- Moves the authored billboard into PlayerGui, once. Returns it either way, so a caller can treat a
-- failed adoption as "still draws, just not clickable" rather than losing the panel altogether.
local function AdoptBillboard(Billboard, Anchor, Coords)
	local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not (Billboard and Anchor and Gui) then
		return Billboard
	end

	if Billboard.Parent == Gui then
		Billboard.Adornee = Anchor
		return Billboard
	end

	Billboard.Name = PANEL_GUI_PREFIX .. tostring(Coords)
	Billboard.Adornee = Anchor
	-- WITHOUT THIS THE PANEL DIES ON RESPAWN. ResetOnSpawn is inherited from LayerCollector and the
	-- authored billboard carries it TRUE - harmless while it sits in workspace, fatal in PlayerGui,
	-- where every death would silently delete the machine's whole panel until something rebound it.
	Billboard.ResetOnSpawn = false
	Billboard.Parent = Gui

	return Billboard
end

-- ============================================================================================
-- GIFTING AN INSTANT (v3.9.191)
-- ============================================================================================
--
-- Marc: "if someone else does it on your island, it prompts it for them saying do you wanna buy this x
-- player x amount of resource". A visitor presses GIFT INSTANT on somebody else's machine, which goes
-- straight to the Robux prompt (the v3.9.191 confirm popup was removed in v3.9.193), and the stack
-- goes to the island's OWNER. The server decides all of that - see ProcessingService.OnRequestInstant / GrantInstant.

-- A BUTTON IN A WORKSPACE BILLBOARD RECEIVES NO INPUT, which is why a visitor could never press anything
-- on your panel (the bee hive's claim button had the same fault). So the visitor's copy is adopted into
-- their PlayerGui like the owner's is - but ONLY for machines that sell an INSTANT, so every other
-- foreign panel behaves exactly as it did before this.
local function AdoptForeign(Billboard, Anchor, OwnerUserId, Coords)
	local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not (Billboard and Anchor and Gui) then
		return Billboard
	end
	if Billboard.Parent ~= Gui then
		Billboard.Name = ForeignGuiName(OwnerUserId, Coords)
		Billboard.ResetOnSpawn = false
		Billboard.Parent = Gui
	end
	Billboard.Adornee = Anchor
	return Billboard
end

local function GiftingAllowed(Coords)
	return InstantProcessorsConfig.GiftEnabled ~= false
		and InstantProcessorsConfig.GetAmount(Coords) > 0
end

-- NO CONFIRM POPUP (Marc, v3.9.193). The v3.9.191 InstantGiftMenu is gone: the frame itself reads
-- GIFT INSTANT, so pressing it goes straight to the Robux prompt, which is its own confirmation.
local function GiftInstant(OwnerUserId, Coords)
	if InstantProcessorsConfig.GetAmount(Coords) <= 0 then
		return
	end
	-- A prompt for a gift with nobody to receive it is Robux for nothing. (The server has a fallback
	-- for a departure AFTER this point - the buyer receives the stack.)
	if not Players:GetPlayerByUserId(OwnerUserId) then
		pcall(Notify.Error, "That player has left the server")
		return
	end
	-- LATCHED FIRST, PROMPTED SECOND - same order, and same reason, as the owner's own INSTANT.
	if InstantRemote then
		InstantRemote:FireServer(Coords, OwnerUserId)
	end
	PurchaseController.PromptProduct(InstantProcessorsConfig.ProductName or "InstantProcess")
end

-- A VISITOR SEES ONLY THE GIFT INSTANT FRAME (Marc, v3.9.198): "remove the Panel frame in the
-- processors for other players just keep the Instant frame". Panel is hidden in ApplyPanelVisibility,
-- which also takes the owner's progress bar with it (it is Panel's child) - that replaces the
-- v3.9.193 bar-under-the-frame layout.
--
-- WITH PANEL GONE THE FRAME IS RE-CENTRED OVER THE MACHINE. The billboard is laid out so PANEL sits on
-- the machine (StudsOffset.X shifts it back) and Instant hangs off to the right of it; left like that,
-- the lone frame floats several studs beside the machine. So the visitor's copy gets a StudsOffset that
-- puts Instant's centre exactly where Panel's centre was. Worked from the authored geometry, and the
-- authored offset is stamped so Centre = false puts it back.
local function CentreForeignInstant(Billboard, Panel, Instant, Centre)
	if not (Billboard and Panel and Instant) then
		return
	end
	if Billboard:GetAttribute("_AuthoredStudsOffset") == nil then
		Billboard:SetAttribute("_AuthoredStudsOffset", Billboard.StudsOffset)
	end
	local Authored = Billboard:GetAttribute("_AuthoredStudsOffset")

	local Want = Authored
	if Centre then
		local Width = Billboard.Size.X.Scale
		local function CentreOf(Frame)
			return Frame.Position.X.Scale + Frame.Size.X.Scale * (0.5 - Frame.AnchorPoint.X)
		end
		-- Where Panel's centre sits relative to the adornee, and where Instant's would with no offset.
		local Target = Authored.X + (CentreOf(Panel) - 0.5) * Width
		local InstantFromMiddle = (CentreOf(Instant) - 0.5) * Width
		Want = Vector3.new(Target - InstantFromMiddle, Authored.Y, Authored.Z)
	end

	if Billboard.StudsOffset ~= Want then
		Billboard.StudsOffset = Want
	end
end

local function GetPlot()
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild(ProcessingConfig.PlotsFolderName or "Plots")
	if not Plots then
		local Container = GameWorld and GameWorld:FindFirstChild("Plots")
		Plots = Container
	end
	return Plots and Plots:FindFirstChild(LocalPlayer.Name)
end

-- What a press should feel like. The panel's button is bound directly rather than through Buttonize,
-- so none of Buttonize's usual press behaviour applies here and it has to be done by hand - otherwise
-- the panel is the only thing in the game that reacts to nothing when pressed.
-- A burst of sparkles at the MACHINE when a batch is queued.
--
-- The panel already sparkles on press, but that is the button reacting. This is the machine itself
-- reacting, which is what the loom otherwise lacks entirely - it has no moving part, no emitters and
-- nothing that changes while it works.
--
-- Emitted with Emit() for an exact count rather than enabled for a window: a rate-based window gives
-- two or three particles or none depending on frame timing.
-- Shakes a machine's whole model while it is working.
--
-- Driven off a REST POSE captured once, not from the model's current pivot: compounding an offset
-- onto its own output drifts the model away from where it was authored, which is what the windmill
-- fix in 2.8.7 had to avoid.
--
-- Restored to that exact pose when work stops, so a machine cannot creep across its tile over a long
-- session.
local ShakeStates = {}

local function StepShake(Coords, Model, Entry, Working)
	if not Model or not Model.Parent then
		return
	end

	local Amount = tonumber(Entry.ShakeStuds) or 0
	local Degrees = tonumber(Entry.ShakeDegrees) or 0
	if Amount <= 0 and Degrees <= 0 then
		return
	end

	local State = ShakeStates[Coords]
	if not State then
		local Ok, Pivot = pcall(function()
			return Model:GetPivot()
		end)
		if not Ok then
			return
		end
		State = { Rest = Pivot, Shaking = false }
		ShakeStates[Coords] = State
	end

	if not Working then
		-- Put back exactly, once, rather than every frame - a machine that is not running should cost
		-- nothing.
		if State.Shaking then
			State.Shaking = false
			Model:PivotTo(State.Rest)
		end
		return
	end

	State.Shaking = true

	local Speed = tonumber(Entry.ShakeSpeed) or 25
	local Now = os.clock() * Speed

	-- Two different frequencies per axis, so it judders rather than sliding back and forth on a
	-- single sine.
	local OffsetX = math.sin(Now) * Amount
	local OffsetZ = math.cos(Now * 1.37) * Amount
	local Twist = math.sin(Now * 0.83) * math.rad(Degrees)

	Model:PivotTo(State.Rest * CFrame.new(OffsetX, 0, OffsetZ) * CFrame.Angles(0, Twist, 0))
end

-- Shakes a machine for a moment as a batch starts.
--
-- Every part is anchored, so this moves the MODEL rather than applying force - and it restores the
-- exact resting pivot at the end rather than tweening back, since a machine left a fraction out of
-- place accumulates over a session.
--
-- Guarded per model: pressing again mid-shake would start a second one from an already-displaced
-- pose, and the two would fight over the pivot.
local Shaking = {}

local function ShakeMachine(Entry, Model)
	if not Model or not Entry or not Entry.ShakeSeconds or Shaking[Model] then
		return
	end
	Shaking[Model] = true

	local Ok, Rest = pcall(function()
		return Model:GetPivot()
	end)
	if not Ok then
		Shaking[Model] = nil
		return
	end

	local Seconds = tonumber(Entry.ShakeSeconds) or 0.5
	local Studs = tonumber(Entry.ShakeStuds) or 0.12
	local Degrees = math.rad(tonumber(Entry.ShakeDegrees) or 1.2)

	task.spawn(function()
		local Started = os.clock()

		while os.clock() - Started < Seconds do
			if not Model.Parent then
				break
			end

			-- Eased out over the window, so it settles rather than stopping dead.
			local Progress = (os.clock() - Started) / Seconds
			local Falloff = 1 - Progress

			local Offset = Vector3.new(
				(math.random() - 0.5) * 2 * Studs * Falloff,
				(math.random() - 0.5) * 2 * Studs * Falloff * 0.4,
				(math.random() - 0.5) * 2 * Studs * Falloff
			)
			local Twist = (math.random() - 0.5) * 2 * Degrees * Falloff

			Model:PivotTo(Rest * CFrame.new(Offset) * CFrame.Angles(0, Twist, 0))
			RunService.Heartbeat:Wait()
		end

		if Model.Parent then
			Model:PivotTo(Rest)
		end
		Shaking[Model] = nil
	end)
end

local function PlayPressVfx(Entry, Model)
	if not Entry or not Entry.PressVfxName or not Model then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Entry.PressVfxFolder or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(Entry.PressVfxName)
	if not Template then
		return
	end

	local Ok, Pivot = pcall(function()
		return Model:GetPivot()
	end)
	if not Ok then
		return
	end

	local Burst = Template:Clone()
	if Burst:IsA("BasePart") then
		Burst.Anchored = true
		Burst.CanCollide = false
		Burst.CanQuery = false
		Burst.CanTouch = false
		Burst.CastShadow = false
		Burst.Transparency = 1
		Burst.CFrame = CFrame.new(Pivot.Position + Vector3.new(0, tonumber(Entry.PressVfxHeightStuds) or 3, 0))
	end

	local Longest = 0
	for _, D in ipairs(Burst:GetDescendants()) do
		if D:IsA("ParticleEmitter") then
			D.Enabled = false
			-- ASKED FOR EXPLICITLY: Emit fires even with Enabled false, so ParticleController's watcher
			-- cannot gate a burst from outside. See the note there.
			if SettingsApplyController.GetSetting("Particles") ~= false then
				D:Emit(math.max(1, math.floor(D.Rate * (tonumber(Entry.PressVfxSeconds) or 0.25))))
			end
			Longest = math.max(Longest, D.Lifetime.Max)
		end
	end

	Burst.Parent = workspace
	Debris:AddItem(Burst, Longest + 0.3)
end

local function PressFeedback(Process)
	-- Click sound, matching every other button.
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(ProcessingConfig.ClickSoundName or "Click", true)
	if Template and Template:IsA("Sound") then
		local Sound = Template:Clone()
		Sound.Parent = Process
		Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
		Sound:Play()
	end

	-- Squash and rebound, the same shape Buttonize gives a normal button.
	local Scale = Process:FindFirstChildOfClass("UIScale")
	if Scale then
		Scale.Scale = 0.88
		TweenService:Create(Scale, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	end

	-- Stars off the button, same call the merchant's SELL buttons use.
	pcall(function()
		MenuController.Sparkles(Process, ProcessingConfig.ClickSparkleCount or 18)
	end)
end

-- The PROCESS button greys out when a press would do nothing.
--
-- The press was already refused - by the click handler's own check and again by the server - but a
-- button that looks ready and then tells you off is worse than one that shows it is not. Greying is the
-- readable half of a rule the server still owns, the same split the worker roster uses for locked
-- sections.
--
-- Colours come from the AUTHORED button, captured on bind, so re-styling the panel in Studio is not
-- silently overridden by a hardcoded value here. Only the background and its gradient change; the
-- PROCESS label is left alone, since greying that too makes it unreadable against the grey.
--
-- The GREY moved to Client.GAME.UI.DisabledGradient (v3.8.93) and the upgrade rows and the tool stands
-- now wear it too. THIS button's look is unchanged - it was the one the other two were matched to.
local DisabledColor = Color3.fromRGB(255, 255, 255)

local function SetProcessEnabled(State, Enabled)
	-- Only on the CHANGE. Render runs on every inventory update as well as every server push, and this
	-- is otherwise a property write per machine per tick for a button whose look has not moved.
	if State.ProcessEnabled == Enabled then
		return
	end
	State.ProcessEnabled = Enabled

	local Process = State.ProcessFrame
	if not Process or not Process.Parent then
		return
	end

	if State.ProcessColor then
		Process.BackgroundColor3 = Enabled and State.ProcessColor or DisabledColor
	end

	local Gradient = State.ProcessGradient
	if Gradient and Gradient.Parent and State.ProcessGradientColor then
		Gradient.Color = Enabled and State.ProcessGradientColor or DisabledGradient.For(Gradient)
	end
end

local function Render(Coords)
	local State = Panels[Coords]
	if not State or not State.Panel.Parent then
		return
	end

	local Panel = State.Panel
	local Entry = State.Entry

	local Held = InventoryClient.GetAmount(Entry.Input) or 0
	local Remaining = State.Remaining or 0
	local Processed = State.Processed or 0
	local Ratio = Entry.Ratio or 1
	local Fraction = ProcessingConfig.ClickFraction or 0.5

	-- FindFirstChild all the way down (v3.9.249). The panel replicates piecewise, and a Render that ran
	-- before Conversion (or its From/To) had arrived threw "Conversion is not a valid member of Frame" -
	-- ~110 of them in the live error report, surfacing through the bind sweep's pcall. From and To are
	-- already nil-guarded below, so a missing row just skips its text until the next render.
	local Conversion = Panel:FindFirstChild("Conversion")
	local FromRow = Conversion and Conversion:FindFirstChild("From")
	local ToRow = Conversion and Conversion:FindFirstChild("To")
	local From = FromRow and FromRow:FindFirstChild("Amount")
	local To = ToRow and ToRow:FindFirstChild("Amount")

	-- Always the trade THIS PRESS would make from what is still in the backpack. Queued logs have
	-- already left the inventory and are counted on the bar instead, so showing them here too would
	-- count the same logs twice.
	-- What this press would actually convert. Rounded to whole outputs the same way the server
	-- does, so the panel never promises a brick the machine will refuse to make.
	local PerOutput = math.max(1, math.floor(tonumber(Entry.InputsPerOutput) or 1))
	local Take = (Held > 0) and math.max(1, math.floor(Held * Fraction)) or 0
	local Outputs = math.floor(Take / PerOutput)

	-- Mirrors the server's floor: holding enough for one output always shows one, so the panel never
	-- reads 0 while the machine would actually accept the press.
	if Outputs < 1 and Held >= PerOutput then
		Outputs = 1
	end

	-- Mirrors the server's per-panel ceiling (MaxInputPerClick), so the panel never promises a batch
	-- bigger than the one the press will actually queue. Same floor of one output for the same reason.
	local MaxInput = tonumber(Entry.MaxInputPerClick)
	if MaxInput and MaxInput >= 1 then
		Outputs = math.min(Outputs, math.max(1, math.floor(MaxInput / PerOutput)))
	end

	-- Fuel caps the batch the same way the server does, so the panel never advertises a bar there is
	-- no coal for.
	local FuelName = Entry.FuelInput
	local FuelPer = math.max(0, math.floor(tonumber(Entry.FuelPerOutput) or 0))
	if FuelName and FuelPer > 0 then
		local FuelHeld = InventoryClient.GetAmount(FuelName) or 0
		Outputs = math.min(Outputs, math.floor(FuelHeld / FuelPer))
	end
	-- The second fuel (v3.9.253, three-ingredient recipes) caps it the same way.
	local Fuel2Name = Entry.Fuel2Input
	local Fuel2Per = math.max(0, math.floor(tonumber(Entry.Fuel2PerOutput) or 0))
	if Fuel2Name and Fuel2Per > 0 then
		local Fuel2Held = InventoryClient.GetAmount(Fuel2Name) or 0
		Outputs = math.min(Outputs, math.floor(Fuel2Held / Fuel2Per))
	end
	-- And the third (v3.9.538, the Gold Furnace's four-ingredient recipe).
	local Fuel3Name = Entry.Fuel3Input
	local Fuel3Per = math.max(0, math.floor(tonumber(Entry.Fuel3PerOutput) or 0))
	if Fuel3Name and Fuel3Per > 0 then
		local Fuel3Held = InventoryClient.GetAmount(Fuel3Name) or 0
		Outputs = math.min(Outputs, math.floor(Fuel3Held / Fuel3Per))
	end

	-- Greyed when this press would produce nothing. Driven by the REAL batch, never by the recipe
	-- fallback below: that fallback exists to show what the machine WANTS, and must not make an
	-- unpressable button look ready.
	SetProcessEnabled(State, Outputs >= 1)

	-- What the panel shows when it cannot show a real batch. Holding nothing - or not enough for one
	-- output, or no fuel to fire it - drove every figure to 0 and the panel read "0 -> 0", which tells a
	-- player nothing about what the machine actually wants. Falling back to ONE output makes it a recipe
	-- card instead: the loom reads 50 -> 1 before the player has ever picked up bamboo, and the smelter
	-- shows its coal.
	--
	-- The MINIMUM, not a guess: one output is by definition the smallest batch the machine will make, so
	-- the input figure beside it is the smallest input that produces anything.
	--
	-- Display only. The press is still refused by the click handler's own check and again by the server,
	-- so this can never advertise a batch into existence.
	local ShownOutputs = (Outputs >= 1) and Outputs or 1

	-- The fuel cost, shown so the coal requirement is visible rather than an invisible rule
	-- that silently caps the batch.
	-- Recursive: the row was moved inside Conversion, so a shallow lookup would return nil and the
	-- fuel amount would silently stop updating.
	local FuelRow = Panel:FindFirstChild("Fuel", true)
	if FuelRow then
		local ShowFuel = FuelName ~= nil and FuelPer > 0
		FuelRow.Visible = ShowFuel
		if ShowFuel then
			local Label = FuelRow:FindFirstChild("Amount")
			if Label then
				-- What THIS press would burn, not the per-bar rate, so it reads like the rest of the row.
				Label.Text = ValueFormatUtils.FormatCompactNumber(ShownOutputs * FuelPer)
			end
		 end
	end
	local Fuel2Row = Panel:FindFirstChild("Fuel2", true)
	if Fuel2Row then
		local ShowFuel2 = Fuel2Name ~= nil and Fuel2Per > 0
		Fuel2Row.Visible = ShowFuel2
		local Label2 = ShowFuel2 and Fuel2Row:FindFirstChild("Amount")
		if Label2 then
			Label2.Text = ValueFormatUtils.FormatCompactNumber(ShownOutputs * Fuel2Per)
		end
	end
	local Fuel3Row = Panel:FindFirstChild("Fuel3", true)
	if Fuel3Row then
		local ShowFuel3 = Fuel3Name ~= nil and Fuel3Per > 0
		Fuel3Row.Visible = ShowFuel3
		local Label3 = ShowFuel3 and Fuel3Row:FindFirstChild("Amount")
		if Label3 then
			Label3.Text = ValueFormatUtils.FormatCompactNumber(ShownOutputs * Fuel3Per)
		end
	end

	local In = ShownOutputs * PerOutput
	local Out = ShownOutputs * Ratio

	if From then
		From.Text = ValueFormatUtils.FormatCompactNumber(In)
	end
	if To then
		To.Text = ValueFormatUtils.FormatCompactNumber(Out)
	end

	-- THE INSTANT FRAME. A FIXED AMOUNT OF THIS MACHINE'S OUTPUT, and nothing to do with the queue,
	-- the input, or what the player is holding (Marc, v3.9.26).
	--
	-- So it is up whenever the machine sells one - running or idle, first press or never used. A
	-- machine with no configured amount does not sell it at all, which is how the Mine is excluded:
	-- absence from the table IS the switch, with no second flag to keep in step.
	local Instant = State.InstantFrame
	if Instant and Instant.Parent then
		local Fixed = InstantProcessorsConfig.GetAmount(Coords)
		local Offer = Fixed > 0

		if Offer then
			local Icon = Instant:FindFirstChild("Icon")
			local AmountLabel = Icon and Icon:FindFirstChild("Amount")
			if AmountLabel then
				AmountLabel.Text = ValueFormatUtils.FormatCompactNumber(Fixed)
			end

			-- The live price, once PurchaseController has fetched it. The authored text is the current
			-- 120 and stands in until then, so the button never reads blank or zero.
			local Buy = Instant:FindFirstChild("Buy")
			local Price = Buy and Buy:FindFirstChild("TextLabel")
			local Cost = PurchaseController.ProductCosts
				and PurchaseController.ProductCosts[InstantProcessorsConfig.ProductName or "InstantProcess"]
			if Price and type(Cost) == "number" and Cost > 0 then
				Price.Text = ValueFormatUtils.FormatCompactNumber(Cost)
			end
		end

		if Instant.Visible ~= Offer then
			Instant.Visible = Offer
		end
	end

	local Progress = Panel:FindFirstChild("Progress")
	local Fill = Progress and Progress:FindFirstChild("Fill", true)
	local Label = Progress and Progress:FindFirstChild("Remaining")

	-- The bar belongs to the CURRENT log, not the batch: it sweeps 0 to full over one item, empties,
	-- and sweeps again for the next. Animated in StepSpin rather than here, since it has to move every
	-- frame and this only runs when the server pushes an update.
	if Remaining <= 0 and Fill then
		Fill.Size = UDim2.fromScale(0, 1)
	end

	if Label then
		-- The QUEUE. Climbs on each press, falls as items convert.
		if Remaining > 0 then
			Label.Text = ValueFormatUtils.FormatCompactNumber(Remaining)
		elseif Outputs >= 1 then
			Label.Text = "Ready"
		elseif Held > 0 then
			-- Holding SOME input but not a whole recipe's worth - or no fuel to fire it. This used to
			-- read "Ready", which now sits right beside a button the panel greys out; the two have to
			-- agree, and they agree by both asking Outputs.
			Label.Text = "Not enough"
		else
			Label.Text = "No " .. (Entry.Input or "materials")
		end
	end
end

-- Turns the machine's moving part while its queue has work. Driven from one Heartbeat over every
-- bound panel rather than a loop each, so a second machine costs nothing extra.
local SpinAngle = 0
-- A plain elapsed clock, so a panel with its own SpinSpeed derives its angle independently of the
-- shared accumulator.
local SpinClock = 0

-- A BillboardGui always turns to face the camera, but a Part does not. So the drawn button swings
-- round with the player while its hitbox stays on a fixed plane, and from any angle except head-on the
-- two point in different directions - which is why the click landed somewhere other than the button.
--
-- This re-poses the hit part every frame: centred on the button's offset measured in the CAMERA's up
-- axis (the same axis the billboard lays out along) and rotated to face the camera.
-- PER-FRAME COST (v3.9.472) [Marc: "get the client fps to 90fps+"]. These three loops run every frame
-- for every machine, idle or not, and used to look the bar up with FindFirstChild and re-write the bar,
-- the spinner, the press and the cart every frame even when nothing had changed. Now the bar is cached,
-- every write happens only on a CHANGE, an idle machine is parked once and left alone, and the hitboxes
-- are only re-aimed when the camera has moved (with a refresh twice a second for anything bound since).
local LastHitboxCameraCF = nil
local LastHitboxRefresh = 0

-- The progress bar's Fill, looked up once per panel instead of twice a frame.
local function CachedFill(State)
	local Fill = State.FillCache
	if not Fill or not Fill.Parent then
		local Progress = State.Panel and State.Panel:FindFirstChild("Progress")
		Fill = Progress and Progress:FindFirstChild("Fill", true) or nil
		State.FillCache = Fill
		State.FillShown = nil
	end
	return Fill
end

local function SetFill(State, Fill, Alpha)
	if State.FillShown ~= Alpha then
		State.FillShown = Alpha
		Fill.Size = UDim2.fromScale(Alpha, 1)
	end
end

local function StepHitboxes()
	local Camera = workspace.CurrentCamera
	if not Camera then
		return
	end

	local CameraCF = Camera.CFrame
	-- "Not moved" within a hair, not exact equality: the camera module re-writes the CFrame every frame
	-- with floating-point jitter, so an exact compare never matched and the pass ran every frame anyway.
	if LastHitboxCameraCF
		and (CameraCF.Position - LastHitboxCameraCF.Position).Magnitude < 0.01
		and CameraCF.LookVector:Dot(LastHitboxCameraCF.LookVector) > 0.99999
		and os.clock() - LastHitboxRefresh < 0.5 then
		return
	end
	LastHitboxCameraCF = CameraCF
	LastHitboxRefresh = os.clock()

	for _, State in pairs(Panels) do
		local Hit = State.HitPart
		local Anchor = State.Anchor
		if Hit and Hit.Parent and Anchor and Anchor.Parent then
			local Centre = Anchor.Position + (CameraCF.UpVector * State.HitOffsetY)
			Hit.CFrame = CFrame.lookAt(Centre, Centre + CameraCF.LookVector, CameraCF.UpVector)
		end
	end
end

-- OTHER PEOPLE'S BARS, on the same beat as your own.
--
-- Only the fill sweep lives here. A visitor has no cart to run, no blade to spin and no saw sound to
-- play - all of that is the owner's client reacting to its own machine - so none of the rest of
-- StepSpin applies, and a second small loop is clearer than threading "is this mine" through that one.
local function StepForeignBars()
	for _, ForOwner in pairs(Foreign) do
		for Coords, State in pairs(ForOwner) do
			local Panel = State.Panel
			if Panel and Panel.Parent then
				local Fill = CachedFill(State)
				if Fill then
					local Alpha = 0
					if (State.Remaining or 0) > 0 and State.ItemStart then
						local Entry = ProcessingConfig.Panels[Coords]
						-- Same order as the owner's bar: the rate the server reported for this batch,
						-- then the panel's config rate, then the global default.
						local Seconds = tonumber(State.Seconds)
							or (Entry and tonumber(Entry.SecondsPerItem))
							or tonumber(ProcessingConfig.SecondsPerItem) or 0.5
						Alpha = math.clamp((os.clock() - State.ItemStart) / Seconds, 0, 1)
					end
					SetFill(State, Fill, Alpha)
				end
			end
		end
	end
end

local function StepSpin(DeltaTime)
	local Speed = tonumber(ProcessingConfig.SpinSpeed) or 14
	SpinAngle += Speed * DeltaTime
	SpinClock += DeltaTime

	for _, State in pairs(Panels) do
		-- A panel whose config entry is missing is SKIPPED rather than crashing the loop.
		--
		-- StepSpin runs every frame for every panel, so one bad entry threw sixty times a second and
		-- stopped every other panel's bar and sound from updating too.
		if not State.Entry then
			continue
		end

		-- HOISTED (v3.8.47). This used to be declared inside the Mine's cart branch further down, which
		-- meant the ONE other place in this loop that reads it - the SoundOnStop test on the one-shot
		-- sound path - was indexing a nil GLOBAL called Entry instead. Live error, caught driving the
		-- sawmill: "attempt to index nil with 'SoundOnStop'", thrown from a Heartbeat handler, so it
		-- takes every other panel's bar and sound down with it exactly as the note above describes.
		local Entry = State.Entry

		local Working = (State.Remaining or 0) > 0

		-- One sweep per log. Clamped, so if a conversion is late the bar sits full rather than
		-- overrunning, and it restarts the moment the next item begins.
		local Fill = CachedFill(State)
		if Fill then
			local Alpha = 0
			if Working and State.ItemStart then
				-- Panel's own rate, so the bar sweep matches the machine rather than the global default.
				-- THE SERVER'S OWN RATE FIRST (v3.9.24). The config figure is the rate BEFORE the
				-- Processing Speed upgrade divides it, and that upgrade is a server-side multiplier this
				-- client cannot see - so an upgraded player's bar crawled while their machine ran fast,
				-- snapping to the next item before the sweep had filled. The push carries the real interval
				-- now; config stays the fallback for a batch that has not reported one yet.
				local Seconds = tonumber(State.Seconds)
					or tonumber(State.Entry.SecondsPerItem)
					or tonumber(ProcessingConfig.SecondsPerItem) or 0.5
				Alpha = math.clamp((os.clock() - State.ItemStart) / Seconds, 0, 1)
			end
			SetFill(State, Fill, Alpha)
		end

		-- The cart runs the rails: in while working, parked at its rest pose when idle. One
		-- continuous in-and-out rather than one trip per item, since items convert every half second
		-- and a trip takes far longer than that.
		local Cart = State.CartPart
		if Cart and Cart.Parent and State.CartRest then
			local Trip = tonumber(Entry.CartSecondsPerTrip) or 1.6
			local Studs = tonumber(Entry.CartTravelStuds) or 0

			-- ONE trip in, then it stays put until the work is done, then one trip out. It used to
			-- shuttle back and forth continuously, which read as a cart that could not make up its
			-- mind rather than one hauling ore.
			local Target = Working and 1 or 0
			local Step = DeltaTime / math.max(Trip, 0.01)
			State.CartAlpha = State.CartAlpha or 0

			if State.CartAlpha < Target then
				State.CartAlpha = math.min(Target, State.CartAlpha + Step)
			elseif State.CartAlpha > Target then
				State.CartAlpha = math.max(Target, State.CartAlpha - Step)
			end

			local Alpha = State.CartAlpha
			-- Moved only while it is actually travelling - a parked cart was re-pivoted every frame.
			if State.CartShown ~= Alpha then
				State.CartShown = Alpha
				local Offset = (Entry.CartTravelAxis == "Z")
					and CFrame.new(0, 0, Studs * Alpha)
					or CFrame.new(Studs * Alpha, 0, 0)
				Cart:PivotTo(State.CartRest * Offset)
			end

			-- Faded out as it goes in, so it reads as being inside the mine rather than clipped
			-- through its wall. Only applied on CHANGE, since this is a per-part write.
			local Faded = math.clamp((Alpha - 0.45) / 0.35, 0, 1)
			if State.CartFade ~= Faded then
				State.CartFade = Faded
				for Part, Base in pairs(State.CartTransparency or {}) do
					if Part.Parent then
						Part.Transparency = Base + (1 - Base) * Faded
					end
				end
			end
		end

		local Part = State.SpinPart
		if Part and Part.Parent then
			-- A MODEL is pivoted; a PART is assigned.
			--
			-- Assigning .CFrame on a Model ERRORS, and this loop also drives the fill bar, the emitters
			-- and the run sound for EVERY panel - so one Model spin part threw here each frame and took
			-- every other machine's visuals down with it. That is what "all the processors broke" was.
			--
			-- Setting a part's CFrame does not carry its child parts either, which is why a VFX rig with
			-- emitters on children has to be a Model in the first place.
			local Axis = State.Entry.SpinAxis or "Z"
			local Angle = tonumber(State.Entry.SpinSpeed) and (SpinClock * State.Entry.SpinSpeed) or SpinAngle
			local Rotation = Axis == "Y" and CFrame.Angles(0, Angle, 0)
				or Axis == "X" and CFrame.Angles(Angle, 0, 0)
				or CFrame.Angles(0, 0, Angle)

			local Goal = Working and (State.SpinRest * Rotation) or State.SpinRest
			-- An idle machine is put back at rest ONCE and then left alone, not re-assigned every frame.
			if Goal and (Working or not State.SpinParked) then
				State.SpinParked = not Working
				if Part:IsA("Model") then
					Part:PivotTo(Goal)
				else
					Part.CFrame = Goal
				end
			end
		end

		-- THE PRESS (v3.9.264): straight down PressDepth studs and back up, once every PressSeconds, for as
		-- long as the machine works; at rest it sits exactly where it was authored. A smooth cosine, so it
		-- eases at the top and bottom instead of jerking. World-down, so a rotated model still presses down.
		local Press = State.PressPart
		if Press and Press.Parent and State.PressRest then
			local Depth = tonumber(State.Entry.PressDepth) or 1.5
			local Period = math.max(0.1, tonumber(State.Entry.PressSeconds) or 0.8)
			local Drop = Working and Depth * (1 - math.cos(SpinClock / Period * math.pi * 2)) / 2 or 0
			local Goal = State.PressRest - Vector3.new(0, Drop, 0)
			-- Parked once when idle, like the spinner.
			if Working or not State.PressParked then
				State.PressParked = not Working
				if Press:IsA("Model") then
					Press:PivotTo(Goal)
				else
					Press.CFrame = Goal
				end
			end
		end

		-- Toggled only on the CHANGE, not every frame, so this is not sixty property writes a second
		-- per emitter for a machine that has been idle all along.
		if State.EmittersOn ~= Working then
			State.EmittersOn = Working

			for _, Emitter in ipairs(State.Emitters or {}) do
				if Emitter.Parent then
					Emitter.Enabled = Working
				end
			end

			-- Started once when work BEGINS, and never stopped. Two reasons:
			--
			-- Stopping it when the queue emptied cut the 2.38s clip off partway through, which is the
			-- "stops midway" - a half-second batch would start the saw and kill it almost immediately.
			-- Letting it play out means a press always produces one complete saw sound.
			--
			-- And it no longer loops, so a long batch hears the saw once at the start rather than
			-- grinding continuously for the whole run.
			local Sound = State.RunSound
			if Sound and Sound.Parent then
				if Sound.Looped then
					-- A continuous machine like the sawmill: runs for as long as there is work.
					if Working then
						if not Sound.IsPlaying then
							Sound:Play()
						end
					else
						Sound:Stop()
					end
				elseif Working or Entry.SoundOnStop == true then
					-- A one-shot fires when work BEGINS. It used to fire on either transition, which
					-- meant every batch played the clip twice - once starting, once finishing.
					--
					-- The mine is the exception: the cart should sound as it sets off AND as it
					-- returns, so it opts in through SoundOnStop rather than every machine paying for
					-- its behaviour.
					if not Sound.IsPlaying then
						-- Guarded so a batch starting again mid-clip does not layer a second copy.
						Sound:Play()
					end
				end
			end
		end
	end
end

local function BindPanel(Coords, Entry, Tile)
	-- Anything an earlier bind of this machine connected, before a single new handler goes on.
	DropConnections(Coords)

	local Anchor = Tile:FindFirstChild(ProcessingConfig.PanelName or "ProcessorPanel")
	-- BindPanel only ever runs for the local player's own tiles, so Mine is true by construction here.
	local Billboard = ResolveBillboard(Anchor, Coords, true)
	Billboard = AdoptBillboard(Billboard, Anchor, Coords)
	local Panel = Billboard and Billboard:FindFirstChild("Panel")
	if not Panel then
		return
	end

	local Title = Panel:FindFirstChild("Title")
	if Title then
		Title.Text = Entry.Title or Coords
	end

	-- ICONS FROM THE RECIPE (v3.9.248). These used to be authored by hand on each panel, so a panel copied
	-- from another machine kept that machine's icons - the Birch Sawmill showed Logs -> Planks. Now the
	-- input, output and fuel icons are taken from ItemCatalog for THIS entry. Anything without a catalog
	-- image (the Mine's Cash output) keeps its authored icon.
	local function SetIcon(Holder, ItemName)
		local Icon = Holder and Holder:FindFirstChild("Icon")
		local CatalogEntry = ItemName and ItemCatalog.Items[ItemName]
		if Icon and Icon:IsA("ImageLabel") and CatalogEntry and CatalogEntry.Image and CatalogEntry.Image ~= "" then
			Icon.Image = CatalogEntry.Image
		end
	end
	local Conversion = Panel:FindFirstChild("Conversion")
	if Conversion then
		SetIcon(Conversion:FindFirstChild("From"), Entry.Input)
		SetIcon(Conversion:FindFirstChild("To"), Entry.Output)
		SetIcon(Conversion:FindFirstChild("Fuel"), Entry.FuelInput)
		SetIcon(Conversion:FindFirstChild("Fuel2"), Entry.Fuel2Input)
		SetIcon(Conversion:FindFirstChild("Fuel3"), Entry.Fuel3Input)
	end
	SetIcon(Billboard:FindFirstChild("Instant"), Entry.Output)

	local SpinPart = nil
	local PressPart = nil
	local CartPart = nil
	local Emitters = {}
	local RunSound = nil

	if Entry.ModelName then
		local Model = Tile:FindFirstChild(Entry.ModelName)
		if Model then
			if Entry.SpinPart then
				SpinPart = Model:FindFirstChild(Entry.SpinPart, true)
			end

			if Entry.PressPart then
				PressPart = Model:FindFirstChild(Entry.PressPart, true)
			end

			if Entry.CartPart then
				CartPart = Model:FindFirstChild(Entry.CartPart, true)
			end

			-- Every emitter on the machine, whatever it is called. The sawmill carries three across
			-- the blade and two attachments, and naming them individually would break the moment a
			-- machine is re-authored with different ones.
			for _, Descendant in ipairs(Model:GetDescendants()) do
				if Descendant:IsA("ParticleEmitter") or Descendant:IsA("Beam") or Descendant:IsA("Trail") then
				-- Beams and Trails as well as emitters.
				--
				-- Only ParticleEmitter was collected before, so a machine decorated with beams - the
				-- Potion Station - had them glowing permanently while its particles correctly went dark
				-- between batches.
					Descendant.Enabled = false
					Emitters[#Emitters + 1] = Descendant
				end
			end

			-- ONE looped sound for the machine, not one per press.
			--
			-- The saw clip is 2.38s. Playing it per click meant spamming the button stacked a dozen
			-- overlapping copies into a mush, and the sound outlasted short batches. Looping it against
			-- the working state instead means a press can never layer it, and what you hear matches the
			-- blade actually turning.
			-- Hosted on the part the machine says, so the mine's sound comes from the CART rather
			-- than wherever the model happens to list a part first.
			-- Must be a BASEPART. SoundPart names MINECART, which is a Model, and a Sound parented
			-- to a Model is not positional at all - it plays at full volume across the whole map,
			-- which is why the cart could be heard off the plot.
			local Host = Entry.SoundPart and Model:FindFirstChild(Entry.SoundPart, true) or SpinPart
			if Host and not Host:IsA("BasePart") then
				Host = Host:FindFirstChildWhichIsA("BasePart", true)
			end
			Host = Host or Model:FindFirstChildWhichIsA("BasePart", true)

			local Template = SoundService:FindFirstChild("SFX")
			Template = Template and Template:FindFirstChild(Entry.SoundName or ProcessingConfig.SoundName or "Saw", true)

			if Host and Template and Template:IsA("Sound") then
				-- Cleared across the WHOLE machine, not just this host. A rebind can resolve a
				-- different host part, and clearing only that one leaves the previous sound alive -
				-- which is how the saw ended up playing twice.
				for _, Existing in ipairs(Model:GetDescendants()) do
					if Existing:IsA("Sound") and Existing.Name == "_ProcessLoop" then
						Existing:Destroy()
					end
				end

				RunSound = Template:Clone()
				RunSound.Name = "_ProcessLoop"
				-- NOT looped. Looping meant the saw ran continuously for the whole batch, which is
				-- far too much for a machine that converts an item every half second.
				-- Looped only where the machine says so: a 10s-per-item mine would be silent most of the run
				-- on a one-shot, while the saw is over in moments and should not grind.
				RunSound.Looped = Entry.SoundLooped == true

				-- Audible at the machine, not across the island. Without a rolloff a world sound
				-- carries far further than it should and you hear the mine from another plot.
				RunSound.RollOffMode = Enum.RollOffMode.Linear
				RunSound.RollOffMinDistance = tonumber(Entry.SoundMinDistance) or 8
				RunSound.RollOffMaxDistance = tonumber(Entry.SoundMaxDistance) or 45

				RunSound.Parent = Host
			end
		end
	end

	Panels[Coords] = {
		Panel = Panel,
		Entry = Entry,
		-- Stored unconditionally, not just where a hit part exists: the staleness sweep asks the ANCHOR
		-- whether this machine's tile is still standing, since the panel itself no longer lives in the
		-- tile once it has been adopted into PlayerGui.
		Anchor = Anchor,
		Remaining = 0,
		Processed = 0,
		ItemStart = nil,
		SpinPart = SpinPart,
		CartPart = CartPart,
		-- Rest pivot captured once so the cart always returns exactly where it was authored.
		CartRest = CartPart and CartPart:GetPivot() or nil,
		CartAlpha = 0,
		-- Authored transparency per part, so fading back in restores exactly what the artist set
		-- rather than forcing everything to 0.
		CartTransparency = (function()
			if not CartPart then
				return nil
			end
			local Map = {}
			for _, D in ipairs(CartPart:GetDescendants()) do
				if D:IsA("BasePart") then
					Map[D] = D.Transparency
				end
			end
			return Map
		end)(),
		Emitters = Emitters,
		EmittersOn = false,
		-- The machine model, kept so an effect can be played AT it rather than re-resolved.
		Model = Model,
		RunSound = RunSound,
		-- Rest pose captured once, so the blade returns exactly where it started when idle.
		SpinRest = SpinPart and (SpinPart:IsA("Model") and SpinPart:GetPivot() or SpinPart.CFrame) or nil,
		-- The PRESS (v3.9.264, the Jam Press): moves straight down and back up while working, returning to
		-- this exact rest pose when the machine stops.
		PressPart = PressPart,
		PressRest = PressPart and (PressPart:IsA("Model") and PressPart:GetPivot() or PressPart.CFrame) or nil,
	}

	-- THE PANEL'S OWN GUI BUTTON IS THE CLICK TARGET AGAIN (v3.8.89), which is only possible because the
	-- billboard was moved into PlayerGui above - see the long note by PANEL_GUI_PREFIX.
	--
	-- InputSink.Activate is asserted here rather than authored onto eleven assets, so a new machine needs
	-- no art change and Marc does not have to re-save every tile. It is NOT what fixed the bug: the
	-- button carried InputSink = None, which is only the default a fresh GuiButton is born with, and
	-- setting it while the billboard was still in workspace changed nothing at all - measured. The parent
	-- is the fix; this is correctness layered on top of it.
	local Process = Panel:FindFirstChild("Process")
	local ProcessButton = Process and Process:FindFirstChild("ActualButton")

	if ProcessButton and ProcessButton:IsA("GuiButton") then
		ProcessButton.InputSink = Enum.InputSink.Activate
		ProcessButton.Active = true
		ProcessButton.Interactable = true
		-- A BIGGER TARGET THAN THE ART (v3.9.577). The button is 0.24 of the panel's height, and the panel is sized
		-- in studs - measured on a Galaxy A06 from a normal standing distance it was 51 x 12 pixels on a screen 338
		-- tall, and MakePlanks is the tutorial step that lost the most players. Only the invisible button grows, so
		-- nothing changes to look at. Asserted here for the same reason as InputSink above, in scale.
		ProcessButton.AnchorPoint = Vector2.new(0.5, 1)
		ProcessButton.Position = UDim2.fromScale(0.5, 1.1)
		ProcessButton.Size = UDim2.fromScale(1.3, 2.4)
		Panels[Coords].ProcessButton = ProcessButton
	end

	-- KEPT AS THE SECOND WAY IN, not replaced. The detector is what ConsoleActivateController presses on
	-- a gamepad, and it costs nothing to leave a mouse path on it as well for anyone standing in front
	-- of the machine with nothing in the way.
	-- On the button's own part, so only the button is clickable - not the board and not the text.
	local HitPart = Tile:FindFirstChild("ProcessorButton")
	local Detector = HitPart and HitPart:FindFirstChildOfClass("ClickDetector")

	-- Captured from the authored button so the greyed state can be undone EXACTLY, rather than
	-- restored to a hardcoded colour that would quietly override a restyle.
	if Process then
		local Gradient = Process:FindFirstChildOfClass("UIGradient")
		Panels[Coords].ProcessFrame = Process
		Panels[Coords].ProcessColor = Process.BackgroundColor3
		Panels[Coords].ProcessGradient = Gradient
		Panels[Coords].ProcessGradientColor = Gradient and Gradient.Color
	end

	if HitPart and Process then
		-- Where the button sits within the billboard, measured from its centre. Recomputed from the
		-- button's own scale values so it stays correct if the panel is resized.
		local PanelH = Billboard.Size.Y.Scale
		local BtnH = Process.Size.Y.Scale * PanelH
		local CentreFromTop = (Process.Position.Y.Scale * PanelH) - (BtnH / 2)

		Panels[Coords].HitPart = HitPart
		Panels[Coords].Anchor = Anchor
		Panels[Coords].HitOffsetY = (PanelH / 2) - CentreFromTop
	end

	if Process then
		-- ONE handler, THREE ways in now: the panel's GUI button, a mouse click on the world detector,
		-- and the gamepad. Extracted rather than duplicated so the affordability refusals below cannot
		-- drift between them.
		--
		-- ONE PRESS IS STILL ONE BATCH. The GUI button sinks the click, so the detector beneath it should
		-- never also see it - but the two paths now overlap by construction and queueing a batch twice is
		-- the player's materials. Far cheaper to guard than to reason about every input ordering.
		local LastActivateAt = 0
		local function Activate()
			local Now = os.clock()
			if Now - LastActivateAt < 0.12 then
				return
			end
			LastActivateAt = Now

			-- Refused before the request goes out, so the player is told WHY rather than watching a
			-- press do nothing. The server refuses too; this is the explanation.
			--
			-- Checks the MAIN input as well as the fuel: a loom needs fifty bamboo, and pressing with
			-- forty did nothing at all with no indication which of the two was short.
			local function NameOf(ItemName)
				local Item = ItemCatalog.Items[ItemName]
				return (Item and Item.DisplayName) or ItemName
			end

			local PerOutput = math.max(1, math.floor(tonumber(Entry.InputsPerOutput) or 1))
			local InputHeld = InventoryClient.GetAmount(Entry.Input) or 0
			if InputHeld < PerOutput then
				Notify.Error("Not Enough " .. NameOf(Entry.Input))
				return
			end

			local FuelName = Entry.FuelInput
			local FuelPer = math.max(0, math.floor(tonumber(Entry.FuelPerOutput) or 0))
			if FuelName and FuelPer > 0 then
				local FuelHeld = InventoryClient.GetAmount(FuelName) or 0
				if FuelHeld < FuelPer then
					Notify.Error("Not Enough " .. NameOf(FuelName))
					return
				end
			end
			local Fuel2Name = Entry.Fuel2Input
			local Fuel2Per = math.max(0, math.floor(tonumber(Entry.Fuel2PerOutput) or 0))
			if Fuel2Name and Fuel2Per > 0 then
				local Fuel2Held = InventoryClient.GetAmount(Fuel2Name) or 0
				if Fuel2Held < Fuel2Per then
					Notify.Error("Not Enough " .. NameOf(Fuel2Name))
					return
				end
			end
			local Fuel3Name = Entry.Fuel3Input
			local Fuel3Per = math.max(0, math.floor(tonumber(Entry.Fuel3PerOutput) or 0))
			if Fuel3Name and Fuel3Per > 0 then
				local Fuel3Held = InventoryClient.GetAmount(Fuel3Name) or 0
				if Fuel3Held < Fuel3Per then
					Notify.Error("Not Enough " .. NameOf(Fuel3Name))
					return
				end
			end

			PressFeedback(Process)
			PlayPressVfx(Entry, Model)
			ShakeMachine(Entry, Model)
			if RequestRemote then
				RequestRemote:FireServer(Coords)
			end
		end

		-- THE PRIMARY PATH. A GuiButton is hit-tested in screen space by the GUI system rather than by a
		-- ray through the world, so nothing standing in front of the machine can block it - which is the
		-- whole bug. The billboard is AlwaysOnTop, so it is always drawn and therefore always pressable
		-- for as long as it is within MaxDistance.
		PanelConnections[Coords] = {}

		if ProcessButton and ProcessButton:IsA("GuiButton") then
			table.insert(PanelConnections[Coords], ProcessButton.Activated:Connect(Activate))
		end

		-- THE INSTANT BUTTON (v3.9.25). A sibling of Panel, so it is resolved off the billboard.
		local InstantFrame = Panel.Parent and Panel.Parent:FindFirstChild("Instant")
		Panels[Coords].InstantFrame = InstantFrame

		local InstantBuy = InstantFrame and InstantFrame:FindFirstChild("Buy")
		local InstantButton = InstantBuy and InstantBuy:FindFirstChild("ActualButton")
		if InstantButton and InstantButton:IsA("GuiButton") then
			-- Same three properties the PROCESS button needs, and for the same reason: a GuiButton is
			-- hit-tested in screen space, so nothing standing in front of the machine can block it.
			InstantButton.InputSink = Enum.InputSink.Activate
			InstantButton.Active = true
			InstantButton.Interactable = true

			local LastInstantAt = 0
			table.insert(PanelConnections[Coords], InstantButton.Activated:Connect(function()
				-- Longer than the PROCESS debounce: this opens a Roblox purchase prompt, and firing two
				-- of those at one machine is worse than queueing a batch twice.
				local Now = os.clock()
				if Now - LastInstantAt < 0.5 then
					return
				end
				LastInstantAt = Now

				-- Re-read at press time rather than trusting what the frame was drawn with. The server
				-- checks this too; refusing here just avoids opening a prompt for nothing.
				local Fixed = InstantProcessorsConfig.GetAmount(Coords)
				if Fixed <= 0 then
					return
				end

				PressFeedback(InstantBuy)

				-- LATCHED FIRST, PROMPTED SECOND, AND THAT ORDER MATTERS. A dev-product receipt carries
				-- only a product id, so the server has to already know which machine this was for by the
				-- time the purchase clears. Same shape as the merchant's buy intent.
				if InstantRemote then
					InstantRemote:FireServer(Coords)
				end

				PurchaseController.PromptProduct(InstantProcessorsConfig.ProductName or "InstantProcess")
			end))
		end

		if Detector then
			table.insert(PanelConnections[Coords], Detector.MouseClick:Connect(Activate))

			-- A CLICKDETECTOR NEEDS A MOUSE, and a console player has none - these machines were entirely
			-- inert on a pad. Registering the detector lets ConsoleActivateController press the nearest one
			-- in range with a button instead. Range is read off this same detector, so a foreign machine -
			-- which is zeroed further down - can never be picked.
			ConsoleActivateController.Register("Processor:" .. tostring(Coords), Detector, Activate)
		end

		-- The hint. Hidden off-console by KeybindIconManager, and hidden on a foreign machine by
		-- ApplyPanelVisibility toggling the holder - see the note there.
		ConsoleActivateController.AttachGlyph(Process)
	end

	Render(Coords)
end

-- EVERY OTHER PLAYER'S MACHINES ARE SHOWING THEIR AUTHORED TEMPLATE, so this client turns them off.
--
-- A panel is rendered by the OWNER'S client and nobody else's: Render only ever runs for the panels in
-- this module's Panels table, and TryBindAll only ever fills that from the local player's own plot. A
-- client's writes to a replicated instance are local, so nothing the owner draws on their sawmill ever
-- reaches a visitor.
--
-- What the visitor sees instead is the template exactly as it sits in Assets.GAME.Plot: "310 left", a
-- progress bar frozen at 38%, "0" converting into "0", and a PROCESS button lit up as though it were
-- ready. Every machine on every island in the server, all reading the same nonsense.
--
-- A VISITOR SEES THE MACHINE, NOT THE CONTROLS (Marc's call, v3.8.52). The panel stays up so another
-- player's island reads as a working farm rather than a row of unlabelled props, but it is turned into
-- a RECIPE CARD: title, and what this machine turns into what, for one output.
--
-- WHAT IS TAKEN OFF IT, and why each one:
--   Process   the button. It is the whole point - a visitor must not be able to run the machine. The
--             server refuses them anyway (v3.8.49 requires the tile to be yours), so this is the
--             readable half of a rule the server owns, the same split the worker roster uses.
--   Progress  the queue. That is the OWNER'S batch, and this client is not told about it - the numbers
--             on it would be the authored template's, which is where "310 left" came from.
--   Detector  the click target. Not bound on this client, so pressing it already did nothing, but a
--             live detector still puts the clickable hand cursor over a button that is now gone.
--
-- The figures come from CONFIG rather than from anyone's inventory: one output's worth of input, which
-- is the same recipe-card fallback Render uses for an idle machine of your own. Nothing about another
-- player's queue or backpack is replicated to show this.
--
-- DRIVEN BOTH WAYS, NEVER ONE. The first version of this only ever turned panels OFF, and a sweep that
-- cannot undo itself is a trap: anything that makes the local plot read as foreign for even one tick -
-- a folder arriving before its name, a rebuild, a rename - blacks out the player's OWN machines
-- permanently, with no path back short of a rejoin. Caught in testing, where a probe that renamed the
-- plot for eight seconds left every one of my own panels dark afterwards.
--
-- Asserting the whole state each pass costs nothing (the writes are guarded on a real change) and is
-- self-healing: whatever went wrong, the next second puts it right.
--
-- The authored activation distance is remembered so "on" restores the number the tile was built with
-- rather than a constant here.
--
-- KEPT ON THE DETECTOR, not in a table beside it. The first attempt used a weak-keyed table and the
-- entries were GONE by the next sweep: an Instance held only by a weak table is collectable however
-- firmly it is parented, because the DataModel's reference is not a Lua one. Measured - the panel came
-- back visible with an activation distance of 0, which is a button you can see and cannot press. An
-- attribute lives with the instance it describes and dies with it, the same reasoning the node hit-lock
-- and the boat's BaseVolume already use.
local ACTIVATION_ATTRIBUTE = "_AuthoredActivationDistance"

-- The queue figure on somebody else's machine. The BAR itself sweeps in StepSpin, like everyone's;
-- this is the number beside it, written when a push lands and again on each visibility sweep.
local function RenderForeign(State)
	local Panel = State and State.Panel
	if not Panel or not Panel.Parent then
		return
	end

	local Progress = Panel:FindFirstChild("Progress")
	if not Progress then
		return
	end

	local Remaining = tonumber(State.Remaining) or 0

	local Label = Progress:FindFirstChild("Remaining")
	if Label then
		if Remaining > 0 then
			Label.Text = ValueFormatUtils.FormatCompactNumber(Remaining)
		else
			-- NOT "Ready", which is what your own idle machine says. Ready is an invitation to press, and
			-- a visitor cannot press this one - the detector is zeroed, no handler is bound on this client
			-- and the server refuses a coord the player does not own. "Idle" reports what the machine is
			-- doing without promising the reader anything.
			Label.Text = "Idle"
		end
	end

	if Remaining <= 0 then
		local Fill = Progress:FindFirstChild("Fill", true)
		if Fill then
			Fill.Size = UDim2.fromScale(0, 1)
		end
	end
end

local function ApplyPanelVisibility(Tile, Entry, Mine, OwnerUserId)
	local Anchor = Tile:FindFirstChild(ProcessingConfig.PanelName or "ProcessorPanel")
	-- Follows the billboard into PlayerGui for your own machines, so this sweep keeps asserting the
	-- state of a panel that is no longer parented under the tile it describes.
	local Billboard = ResolveBillboard(Anchor, Tile.Name, Mine, OwnerUserId)
	-- Only a machine that sells an INSTANT is adopted for a visitor - see AdoptForeign.
	if not Mine and OwnerUserId and Billboard and GiftingAllowed(Tile.Name) then
		Billboard = AdoptForeign(Billboard, Anchor, OwnerUserId, Tile.Name)
	end
	local Panel = Billboard and Billboard:FindFirstChild("Panel")

	-- RESOLVED FIRST, because the panel's range is now derived from it rather than authored beside it.
	local Button = Tile:FindFirstChild("ProcessorButton")
	local Detector = Button and Button:FindFirstChildOfClass("ClickDetector")

	-- Captured the first time this detector is seen with a live distance, so the zeroing further down can
	-- never be what gets remembered.
	if Detector and Detector:GetAttribute(ACTIVATION_ATTRIBUTE) == nil and Detector.MaxActivationDistance > 0 then
		Detector:SetAttribute(ACTIVATION_ATTRIBUTE, Detector.MaxActivationDistance)
	end

	-- CONFIG IS THE SOURCE OF THE RANGE NOW (v3.8.89, Marc asked for both ranges to go up).
	--
	-- It used to be read off whatever MaxActivationDistance each tile happened to be authored with - all
	-- eleven carry 24 - which meant raising the range was an edit to eleven assets and a save of the
	-- place. One number in CONFIG does all of them, and a twelfth machine inherits it for free.
	--
	-- THE PANEL RANGE AND THE PRESS RANGE ARE THE SAME NUMBER NOW, which is the other thing the GUI
	-- button bought. A GuiButton is pressable exactly while it is drawn, and it is drawn exactly while
	-- inside MaxDistance - so the band where the UI was up and the press did nothing cannot exist any
	-- more. Papering over that band is what PanelCameraAllowance was for, and it is no longer applied.
	local Authored = math.max(1, tonumber(ProcessingConfig.PanelRange) or 24)
	-- HELD FOR THE TUTORIAL (v3.9.511) [Marc: "the billboard UI for the processors button that makes everything
	-- black but not the button is weird, cuz when you zoom out on your camera it stops working"]. MaxDistance
	-- is measured from the CAMERA, so zooming out past the range hid the panel and the spotlight had no button
	-- left to cut its hole round. While the tutorial spotlights it (TutorialController sets the attribute), the
	-- panel stays drawn at any zoom.
	if Billboard and Billboard:GetAttribute("TutorialHeld") == true then
		Authored = math.huge
	end

	-- Up for everyone now. Left as an assignment rather than a guarded one so a panel disabled by an
	-- older build of this file comes back on the first sweep.
	if Billboard and not Billboard.Enabled then
		Billboard.Enabled = true
	end

	-- ONE SOURCE FOR THE RANGE (Marc, v3.8.56; the source moved into CONFIG in v3.8.89). The panel used
	-- to appear from 45 studs while the button worked from 24, so there was a band more than twice the
	-- button's reach where the UI was up and the press did nothing.
	--
	-- Asserted every sweep, like everything else here: the authored 45 lives on the instance, so a tile
	-- cloned fresh from the template arrives carrying it again and has to be put right each pass.
	if Billboard and Billboard.MaxDistance ~= Authored then
		Billboard.MaxDistance = Authored
	end

	if Panel then
		-- PANEL IS YOURS ONLY (Marc, v3.9.198). On somebody else's machine only the sibling Instant frame
		-- (GIFT INSTANT) stays; everything below still runs, so the panel is correct if it ever shows.
		if Panel.Visible ~= Mine then
			Panel.Visible = Mine
		end

		-- THE BUTTON STAYS ON EVERY PANEL (Marc, v3.8.54). It was hidden on a visitor's view in 3.8.52;
		-- Marc wants the panel to look like a panel, button and all - it just must not do anything.
		--
		-- INERT RATHER THAN ABSENT, at three layers that already exist: the ClickDetector below is left at
		-- zero range so the press never lands, no click handler is bound on this client for a foreign
		-- machine (BindPanel only ever binds your own), and the server refuses a coord the player does not
		-- own (v3.8.49). Nothing here is the only thing standing between a visitor and someone else's
		-- machine.
		local Process = Panel:FindFirstChild("Process")
		if Process and not Process.Visible then
			Process.Visible = true
		end

		-- THE GUI BUTTON IS MADE INERT ON SOMEBODY ELSE'S MACHINE, asserted both ways like everything
		-- else in this sweep. BindPanel only ever connects a handler for your own tiles, so a visitor's
		-- press already does nothing - but InputSink.Activate would still hand them the hover and the
		-- cursor of a live button, which is a promise the machine will not keep. None is also what the
		-- authored template carries, so this restores rather than invents.
		local PanelButton = Process and Process:FindFirstChild("ActualButton")
		if PanelButton and PanelButton:IsA("GuiButton") then
			local WantSink = Mine and Enum.InputSink.Activate or Enum.InputSink.None
			if PanelButton.InputSink ~= WantSink then
				PanelButton.InputSink = WantSink
			end
		end

		-- THE BUTTON STAYS, THE KEY HINT DOES NOT. A visitor's pad cannot run this machine - the
		-- detector is zeroed, so the activator never offers it as a target - and showing an X on it
		-- would be an instruction that does nothing. The button itself still reads as a button, which
		-- is what Marc asked for in 3.8.54; only the promise of a keypress is taken off.
		--
		-- The HOLDER is what moves, never the image inside it: ownership and platform each keep their
		-- own flag, so this cannot fight KeybindIconManager.
		local KeybindHolder = Process and Process:FindFirstChild("KeybindHolder")
		if KeybindHolder and KeybindHolder.Visible ~= Mine then
			KeybindHolder.Visible = Mine
		end

		-- THE BAR IS UP ON OTHER PEOPLE'S MACHINES NOW (Marc, v3.9.24) - BUT IT FOLLOWS THE STATE, NOT
		-- THE OWNERSHIP.
		--
		-- It was hidden on a visitor's view for one reason: this client was never told another player's
		-- queue, so the bar sat frozen at the authored template's 38% beside a fabricated "310 left". The
		-- server broadcasts the queue now, so for a machine we have state for there is something true to
		-- draw.
		--
		-- Turning it on unconditionally would just bring the lie back wherever there is NO state - a plot
		-- folder whose owner has already left, or a tile met before the first push lands. Measured
		-- against a stand-in plot with no resolvable owner: exactly "310 left" and a fill of 0.38, the
		-- template values, straight back on screen.
		--
		-- RenderForeign runs BEFORE the frame is shown, so the queue figure (or "Idle") and an emptied
		-- fill are already in place - the template's numbers are never drawn for even one frame.
		local Progress = Panel:FindFirstChild("Progress")

		if Mine then
			if Progress and not Progress.Visible then
				Progress.Visible = true
			end
		else
			-- Also where a foreign entry picks up the instance it draws into. The panel is re-resolved
			-- every sweep, so this hands it the NEW one after a plot rebuild rather than leaving it
			-- writing into a destroyed billboard.
			local State = OwnerUserId and GetForeign(OwnerUserId, Tile.Name) or nil
			if State then
				State.Panel = Panel
				RenderForeign(State)
			end

			local Want = State ~= nil
			if Progress and Progress.Visible ~= Want then
				Progress.Visible = Want
			end

			-- THE INSTANT FRAME ON SOMEBODY ELSE'S MACHINE (v3.9.191). It used to be hidden here outright,
			-- because a visitor had nothing they could buy. Now it is a GIFT: it reads GIFT INSTANT,
			-- pressing it opens the Robux prompt, and the stack goes to the OWNER. Since v3.9.198 it is the
			-- ONLY thing a visitor sees - Panel is hidden above - and it is centred over the machine (see
			-- CentreForeignInstant). Drawn with the same amount and price as the
			-- owner's own frame, and hidden where the machine sells no INSTANT or gifting is switched off.
			local Foreign = Panel.Parent and Panel.Parent:FindFirstChild("Instant")
			if Foreign then
				local Offer = OwnerUserId ~= nil and GiftingAllowed(Tile.Name)
				if Offer then
					local Fixed = InstantProcessorsConfig.GetAmount(Tile.Name)
					local Icon = Foreign:FindFirstChild("Icon")
					local AmountLabel = Icon and Icon:FindFirstChild("Amount")
					if AmountLabel then
						AmountLabel.Text = ValueFormatUtils.FormatCompactNumber(Fixed)
					end
					local ForeignBuy = Foreign:FindFirstChild("Buy")
					local PriceLabel = ForeignBuy and ForeignBuy:FindFirstChild("TextLabel")
					local Cost = PurchaseController.ProductCosts
						and PurchaseController.ProductCosts[InstantProcessorsConfig.ProductName or "InstantProcess"]
					if PriceLabel and type(Cost) == "number" and Cost > 0 then
						PriceLabel.Text = ValueFormatUtils.FormatCompactNumber(Cost)
					end

					-- Wired once per button. The closure's owner and coords are fixed for that button,
					-- because the adopted copy is unique to exactly one owner's one machine.
					local ForeignButton = ForeignBuy and ForeignBuy:FindFirstChild("ActualButton")
					if ForeignButton and ForeignButton:IsA("GuiButton") and not ForeignButton:GetAttribute("GiftWired") then
						ForeignButton:SetAttribute("GiftWired", true)
						ForeignButton.InputSink = Enum.InputSink.Activate
						ForeignButton.Active = true
						ForeignButton.Interactable = true
						local GiftOwner, GiftCoords = OwnerUserId, Tile.Name
						local LastPress = 0
						ForeignButton.Activated:Connect(function()
							if os.clock() - LastPress < 0.5 then
								return
							end
							LastPress = os.clock()
							PressFeedback(ForeignBuy)
							GiftInstant(GiftOwner, GiftCoords)
						end)
					end
				end
				if Foreign.Visible ~= Offer then
					Foreign.Visible = Offer
				end

				-- "GIFT INSTANT" rather than "INSTANT" on somebody else's machine. Only ever written on a
				-- visitor's copy, so the owner's own frame keeps its authored title.
				local ForeignTitle = Foreign:FindFirstChild("Title")
				if Offer and ForeignTitle and ForeignTitle.Text ~= "GIFT INSTANT" then
					ForeignTitle.Text = "GIFT INSTANT"
				end

				CentreForeignInstant(Billboard, Panel, Foreign, Offer)
			end
		end

		-- The recipe card. Only written for somebody else's machine - Render owns these labels on your
		-- own, and writing them here as well would fight it every sweep.
		if not Mine and Entry then
			local Title = Panel:FindFirstChild("Title")
			if Title then
				Title.Text = Entry.Title or Title.Text
			end

			local PerOutput = math.max(1, math.floor(tonumber(Entry.InputsPerOutput) or 1))
			local Conversion = Panel:FindFirstChild("Conversion")
			local From = Conversion and Conversion:FindFirstChild("From")
			local To = Conversion and Conversion:FindFirstChild("To")
			local FromAmount = From and From:FindFirstChild("Amount")
			local ToAmount = To and To:FindFirstChild("Amount")

			if FromAmount then
				FromAmount.Text = ValueFormatUtils.FormatCompactNumber(PerOutput)
			end
			if ToAmount then
				ToAmount.Text = ValueFormatUtils.FormatCompactNumber(Entry.Ratio or 1)
			end

			-- Same rule the owner's panel follows: the fuel row is shown only by a machine that burns
			-- something, and it shows what ONE output costs.
			local FuelRow = Panel:FindFirstChild("Fuel", true)
			if FuelRow then
				local FuelPer = math.max(0, math.floor(tonumber(Entry.FuelPerOutput) or 0))
				local ShowFuel = Entry.FuelInput ~= nil and FuelPer > 0
				FuelRow.Visible = ShowFuel
				local FuelAmount = ShowFuel and FuelRow:FindFirstChild("Amount")
				if FuelAmount then
					FuelAmount.Text = ValueFormatUtils.FormatCompactNumber(FuelPer)
				end
			end
			local Fuel2Row = Panel:FindFirstChild("Fuel2", true)
			if Fuel2Row then
				local Fuel2Per = math.max(0, math.floor(tonumber(Entry.Fuel2PerOutput) or 0))
				local ShowFuel2 = Entry.Fuel2Input ~= nil and Fuel2Per > 0
				Fuel2Row.Visible = ShowFuel2
				local Fuel2Amount = ShowFuel2 and Fuel2Row:FindFirstChild("Amount")
				if Fuel2Amount then
					Fuel2Amount.Text = ValueFormatUtils.FormatCompactNumber(Fuel2Per)
				end
			end
			local Fuel3Row = Panel:FindFirstChild("Fuel3", true)
			if Fuel3Row then
				local Fuel3Per = math.max(0, math.floor(tonumber(Entry.Fuel3PerOutput) or 0))
				local ShowFuel3 = Entry.Fuel3Input ~= nil and Fuel3Per > 0
				Fuel3Row.Visible = ShowFuel3
				local Fuel3Amount = ShowFuel3 and Fuel3Row:FindFirstChild("Amount")
				if Fuel3Amount then
					Fuel3Amount.Text = ValueFormatUtils.FormatCompactNumber(Fuel3Per)
				end
			end
		end
	end

	if not Detector then
		return
	end

	local Want = 0
	if Mine then
		Want = Authored
	end

	if Detector.MaxActivationDistance ~= Want then
		Detector.MaxActivationDistance = Want
	end
end

-- A VISITOR'S ADOPTED PANELS OUTLIVE THEIR OWNER unless something removes them: the plot folder can
-- stay behind after its owner leaves, still adorning the copy, and that copy would go on offering a
-- gift to nobody. Swept each pass - gone owner or gone machine, the copy goes.
local function PruneForeignPanels()
	local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not Gui then
		return
	end
	for _, Child in ipairs(Gui:GetChildren()) do
		if Child:IsA("BillboardGui") and string.sub(Child.Name, 1, #FOREIGN_GUI_PREFIX) == FOREIGN_GUI_PREFIX then
			local UserId = tonumber(string.match(Child.Name, "^" .. FOREIGN_GUI_PREFIX .. "(%d+)_"))
			local Alive = UserId ~= nil
				and Players:GetPlayerByUserId(UserId) ~= nil
				and Child.Adornee ~= nil
				and Child.Adornee.Parent ~= nil
			if not Alive then
				Child:Destroy()
			end
		end
	end
end

local function RefreshPanelVisibility()
	pcall(PruneForeignPanels)

	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild(ProcessingConfig.PlotsFolderName or "Plots")
	if not Plots then
		return
	end

	for _, Plot in ipairs(Plots:GetChildren()) do
		local Mine = Plot.Name == LocalPlayer.Name

		-- A plot folder is named after its owner, which is the only link between a broadcast keyed by
		-- user id and the tiles it describes. A plot whose owner has already left resolves to nil and
		-- simply gets no queue drawn on it.
		local Owner = (not Mine) and Players:FindFirstChild(Plot.Name) or nil
		local OwnerUserId = Owner and Owner.UserId or nil

		local Land = Plot:FindFirstChild("Land")
		if Land then
			-- Only the eleven coords that HAVE a machine, rather than a descendant sweep of a plot that
			-- can be 125 tiles: this runs once a second for every player in the server.
			for Coords, Entry in pairs(ProcessingConfig.Panels or {}) do
				local Tile = Land:FindFirstChild(Coords)
				if Tile then
					ApplyPanelVisibility(Tile, Entry, Mine, OwnerUserId)
				end
			end
		end
	end
end

function ProcessorPanelController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Folder = Communication:WaitForChild("GAME"):WaitForChild("Processing")
		RequestRemote = Folder:WaitForChild("RequestProcess")
		StateRemote = Folder:WaitForChild("ProcessState")
		-- Optional: an older place file without it loses the INSTANT button and keeps the rest.
		InstantRemote = Folder:FindFirstChild("RequestInstant")

		StateRemote.OnClientEvent:Connect(function(Coords, State)
			local Entry = Panels[Coords]
			if not Entry or type(State) ~= "table" then
				return
			end
			local WasRemaining = Entry.Remaining or 0
			Entry.Remaining = tonumber(State.Remaining) or 0
			Entry.Processed = tonumber(State.Processed) or 0
			Entry.Seconds = tonumber(State.Seconds)

			-- A new item has started when the count FALLS - one converted, so the next one begins - or
			-- when the queue starts up from nothing. Resetting the clock on those keeps the bar in step
			-- with the server's actual conversions rather than free-running and drifting.
			--
			-- It has NOT started because the count went UP. That is another press stacking onto a queue
			-- that is already running, and the item in the machine carries on converting on the server's
			-- own clock - the press does not touch it. Restarting the sweep there threw away the progress
			-- of an item that had never restarted, so pressing PROCESS mid-run snapped the bar back to
			-- empty and then ran a whole fresh sweep while the machine finished the item it was already
			-- on. Worst on the mine, where an item takes ten seconds.
			--
			-- The ItemStart check covers binding a panel to a machine that is ALREADY working, where
			-- there is no clock to carry on from.
			local Started = (WasRemaining <= 0) or (Entry.Remaining < WasRemaining) or (not Entry.ItemStart)
			if Entry.Remaining > 0 and Started then
				Entry.ItemStart = os.clock()
			end

			Render(Coords)
		end)

		-- SOMEBODY ELSE'S MACHINE (v3.9.24). Same shape as the owner's handler above, including the same
		-- rule for when an item started: the count FALLING means one converted and the next began, the
		-- count rising is another press stacking onto a batch already running and must not restart the
		-- sweep.
		PublicStateRemote = Folder:FindFirstChild("PublicProcessState")
		if PublicStateRemote then
			local function OnPublicState(OwnerUserId, Coords, State)
				OwnerUserId = tonumber(OwnerUserId)
				if not OwnerUserId or type(State) ~= "table" then
					return
				end

				if not (ProcessingConfig.Panels or {})[Coords] then
					return
				end

				-- YOUR OWN MACHINES ARRIVE ON THE OWNER REMOTE, with your Held figure attached. This is a
				-- FireAllClients, so it reaches you as well - taking it here too would put two handlers on
				-- one panel, and this one knows less.
				if OwnerUserId == LocalPlayer.UserId then
					return
				end

				local Entry = GetForeign(OwnerUserId, Coords)
				local WasRemaining = Entry.Remaining or 0
				Entry.Remaining = tonumber(State.Remaining) or 0
				Entry.Processed = tonumber(State.Processed) or 0
				Entry.Seconds = tonumber(State.Seconds)

				local Started = (WasRemaining <= 0)
					or (Entry.Remaining < WasRemaining)
					or (not Entry.ItemStart)
				if Entry.Remaining > 0 and Started then
					Entry.ItemStart = os.clock()
				end

				RenderForeign(Entry)
			end

			-- TAKE OVER FROM THE EARLY LISTENER. No yield between these three steps, so no event can slip in
			-- between the buffer being replayed and the real handler being connected.
			local Buffered = EarlyPublicStates or {}
			EarlyPublicStates = nil
			if EarlyPublicConnection then
				EarlyPublicConnection:Disconnect()
				EarlyPublicConnection = nil
			end
			for _, Event in pairs(Buffered) do
				pcall(OnPublicState, Event[1], Event[2], Event[3])
			end
			PublicStateRemote.OnClientEvent:Connect(OnPublicState)
		end

		-- A machine cannot keep working for somebody who is not here, and their plot folder leaves with
		-- them. The whole owner is dropped rather than each coord, so nothing is left holding a reference
		-- to a billboard that is about to be destroyed.
		Players.PlayerRemoving:Connect(function(Player)
			Foreign[Player.UserId] = nil
		end)

		-- Bound as tiles arrive, since a machine's plot may not be owned yet.
		local function TryBindAll()
			local Plot = GetPlot()
			local LandFolder = Plot and Plot:FindFirstChild("Land")
			if not LandFolder then
				return
			end

			for Coords, Entry in pairs(ProcessingConfig.Panels or {}) do
				local State = Panels[Coords]

				-- A stored panel is only good while its instances are still IN THE WORLD. A data reset
				-- destroys every tile inside Land and rebuilds them, so afterwards the stored Panel,
				-- Anchor, HitPart and ClickDetector all point at destroyed instances - and the click
				-- handler is connected to a detector that no longer exists. Checking only "is there an
				-- entry" meant it never rebound, and the machine went dead until a rejoin.
				--
				-- Same trap ResetDataService documents for LandFolder and the buy pads.
				-- REVERTED: a model-based staleness check was added here and made things far worse.
				--
				-- Marking a panel stale because its model was missing meant any panel that could not find
				-- its model was rebound EVERY SECOND, and each rebind resets Remaining to 0 - so the fill
				-- bar, the sound and the emitters died on every machine rather than just the new two.
				--
				-- Only instances being destroyed counts as stale.
				-- THE PANEL IS NOT IN WORKSPACE ANY MORE (v3.8.89), and testing it as though it were is
				-- exactly the trap the note above describes. An owner's billboard is adopted into PlayerGui
				-- so its button can receive input at all, so IsDescendantOf(workspace) reported STALE on
				-- EVERY sweep: the machine rebound once a second, stacked another click handler each time,
				-- and had Remaining reset to 0 before the bar could ever fill.
				--
				-- That one wrong test produced all three symptoms Marc reported - a press that fired many
				-- times and ate the whole stack, a click sound per stacked handler, and a dead progress bar.
				--
				-- What this actually needs to ask is "was the TILE destroyed and rebuilt". The ANCHOR answers
				-- that: it is the part the billboard adorns and it never leaves the tile. The panel only has
				-- to still be parented somewhere.
				local Stale = State ~= nil
					and (not State.Panel
						or not State.Panel.Parent
						or not State.Anchor
						or not State.Anchor:IsDescendantOf(workspace))

				if Stale then
					Panels[Coords] = nil
					State = nil
				end

				if not State then
					local Tile = LandFolder:FindFirstChild(Coords)
					if Tile then
						BindPanel(Coords, Entry, Tile)
					end
				end
			end
		end

		TryBindAll()
		RefreshPanelVisibility()

		task.spawn(function()
			while true do
				task.wait(1)

				-- BOTH pcall'd, because this loop is the only thing that ever puts a panel back.
				--
				-- An uncaught error in either call kills this thread for the whole session - and then no
				-- machine is ever rebound and no panel is ever re-enabled again, on every processor at
				-- once. That is exactly the shape of "they all disappeared after the cutscene": the
				-- cutscene moves the player 6000 studs up, the plot streams out underneath them, and a
				-- sweep running against half-destroyed tiles is the most likely moment for one of these to
				-- throw.
				--
				-- A swallowed error costs one second of staleness. An unswallowed one costs the rest of the
				-- session, and looks like the feature was deleted.
				local Ok, Error = pcall(TryBindAll)
				if not Ok then
					warn("[ProcessorPanelController] bind sweep: " .. tostring(Error))
				end

				-- On the same tick as the bind sweep: a plot arrives when its owner joins and grows a
				-- tile at a time as they expand, so there is no one moment to do this at.
				Ok, Error = pcall(RefreshPanelVisibility)
				if not Ok then
					warn("[ProcessorPanelController] visibility sweep: " .. tostring(Error))
				end
			end
		end)

		-- The held figure changes as the player chops, so the panel follows the inventory rather than
		-- only updating when the server pushes a queue state.
		RunService.Heartbeat:Connect(StepSpin)
		RunService.Heartbeat:Connect(StepForeignBars)
		RunService.RenderStepped:Connect(StepHitboxes)

		InventoryClient.BindToInventoryUpdate():Connect(function()
			for Coords in pairs(Panels) do
				Render(Coords)
			end
		end)
	end)
end

return ProcessorPanelController
