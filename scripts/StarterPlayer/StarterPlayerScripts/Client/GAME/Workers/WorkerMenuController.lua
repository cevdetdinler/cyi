-- WorkerMenuController.luau
-- The hiring roster: opens on the hut tile's own pad, shows one SECTION per worker type, a card per
-- worker the player owns of that type, a "+ Hire" slot for each remaining one, and lets each worker be
-- pointed at a resource its type can harvest.
--
-- The server owns hiring and targeting entirely (WorkerService.Hire / .SetTarget, behind the
-- HireWorker and SetWorkerTarget RemoteFunctions). This module asks and re-reads; it never decides
-- whether a hire is allowed, what it costs, or whether a target is legal. A locked section is greyed
-- out here AND refused there - the greying is the readable half, not the rule.
--
-- WHERE THE ROSTER COMES FROM: WorkerData is a replicated profile key, so the state is read straight
-- from PlayerDataClient and rebuilt whenever it changes. There is no "get state" remote and no local
-- copy of what the player owns.
--
-- UI CONTRACT (StarterGui.GameUI.<Menu.MenuName>):
--   Header, Close, Inner.ScrollingFrame.Hold,
--   Inner.Templates { SectionTemplate { Title, Cards }, WorkerCardTemplate { Number, ToolIcon,
--                     ResourceIcon, Level, Configure.ActualButton }, HireCardTemplate { ActualButton,
--                     Label, Plus }, OptionTemplate { Icon, Label, Check, ActualButton } },
--   and two SIBLING panels under GameUI:
--   ConfigurePanel { Header, LevelLabel, Hold, Footer.{ BackButton, UpgradeButton.Cost, DoneButton } }
--     Picking a resource tile only TICKS it. DONE commits; BACK, the Close button and walking away
--     all discard. Nothing is sent to the server until DONE.
--   HirePanel      { Header, SlotLabel,  Hold, Footer.{ BackButton, HireButton.Cost } }
--   All of it lives in GameUI rather than RivetUI.Menus, which resets on spawn - see MerchantController.
--
-- API:
--   WorkerMenuController.Start()

local Players = game:GetService("Players")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local Notify = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("Notify"))
local MenuGate = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("MenuGate"))
local FireworkEffect = require(script.Parent.Parent:WaitForChild("Effects"):WaitForChild("FireworkEffect"))
local PlayerDataClient = require(RivetClient:WaitForChild("Data"):WaitForChild("PlayerDataClient"))
local WorkerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("WorkerConfig"))
local WorkerUtils = require(Shared:WaitForChild("GAME"):WaitForChild("Workers"):WaitForChild("WorkerUtils"))
-- For the name and artwork of a material a worker type is still gated on - see MaterialLockedLabel.
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))
local ResourceNodeUtils = require(Shared:WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))

-- WHICH TARGETS EXIST IN THIS GAME AT ALL (v3.9.272) [Marc: "some includes that are not even in the
-- game"]. WorkerConfig offered Miners "Diamond", and there is not one Diamond node on any island - a
-- worker sent after it would stand idle for ever. So a target is only offered when at least one node
-- yielding it is authored somewhere in the island templates (Assets.GAME.Plot). Data-driven on purpose:
-- the day Diamond nodes are placed, Diamond appears in the picker with no code change.
--
-- Scanned ONCE, lazily, on the first configure - the templates are static for the session.
local ExistingMaterials = nil

local function MaterialExistsInGame(Item)
	if not ExistingMaterials then
		ExistingMaterials = {}
		local Assets = ReplicatedStorage:FindFirstChild("Assets")
		local GameAssets = Assets and Assets:FindFirstChild("GAME")
		local Plot = GameAssets and GameAssets:FindFirstChild("Plot")
		if not Plot then
			-- Fail OPEN: with the templates missing, hiding everything would be worse than showing all.
			return true
		end

		-- BY TAG, the way WorkerService finds a worker's nodes - never by model name. Names do not match
		-- the catalog: the birches are authored "BirchTree1" while their node is "Birch Tree", so a
		-- name match hid Birch Logs (v3.9.273). Non-interactive nodes are skipped, as the server skips them.
		local Nodes = ResourceNodeCatalog.Nodes or {}
		for _, Descendant in ipairs(Plot:GetDescendants()) do
			if Descendant:IsA("Model") then
				local NodeName = ResourceNodeUtils.GetNodeNameFromInstance(Descendant)
				local Entry = NodeName and Nodes[NodeName]
				if Entry and Entry.Material and ResourceNodeUtils.IsInteractive(NodeName) then
					ExistingMaterials[Entry.Material] = true
				end
			end
		end
	end

	return ExistingMaterials[Item] == true
end
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))

local WorkerMenuController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Menu = nil
local RestPosition = nil
local PanelRefs = {} -- [Name] = the resolved panel Frame under GameUI
local IsOpen = false
local HireRemote = nil

-- The player's roster, straight from WorkerData: one { Type, Target, Level } per worker, in order. The
-- INDEX into this list is the worker's identity everywhere - on its card, in the configure panel, and
-- in the SetWorkerTarget / UpgradeWorker calls - so it must never be renumbered client-side.
local WorkerList = {}
local UpgradeRemote = nil
local TargetRemote = nil
-- The target this panel last SENT, held only until the server's reply lands in WorkerList. A pick
-- applies on click, so this is an optimistic echo that keeps the tick responsive across the remote
-- round trip - NOT an unconfirmed choice. Cleared if the server refuses, so the tick snaps back.
local ConfigureIndex = nil
local ConfigurePending = nil
-- Which type and slot the hire panel is currently offering.
local HireTypeId = nil
local HireSlotNumber = nil
local CheckAccumulator = 0
local CHECK_INTERVAL = 0.2

-- Settles the raw pad test before it is acted on, so standing on the edge of the hut pad cannot flip
-- the menu open and shut every poll. Separate from SuppressReopen below, which answers a different
-- question: the gate decides whether the PAD says open, SuppressReopen decides whether a menu the
-- player closed by hand is allowed back. See MenuGate.
local Gate = MenuGate.New()

-- Declared up here because OpenConfigure calls it and is defined FIRST. Without the forward
-- declaration the call compiles as a global read, which is nil at runtime - clicking Configure errored.
local LayoutSections
local BuildRoster
local OpenHire

-- WHICH OF ITS SECTION'S SLOTS a worker sits in, from its global roster index.
--
-- The two numbers are not the same thing and only look alike while a player owns one type. The roster
-- is hire order across EVERY type, so four lumberjacks followed by four miners followed by a fifth
-- lumberjack makes that last one global index 9 - and the Lumberjack section read "#1 #2 #3 #4 #9"
-- while the Miner section labelled somebody's FIRST miner "#5".
--
-- The global index is still the worker's identity everywhere it matters - the card's Name, Configure,
-- Upgrade and SetWorkerTarget all address it. This is only what the label says.
--
-- Guests are skipped, the same test CollectIndicesOfType uses, or the numbering would disagree with
-- the cards it is numbering.
local function SlotNumberOf(Index)
	local Entry = WorkerList[Index]
	if not Entry then
		return nil
	end

	local Slot = 0
	for Position, Other in ipairs(WorkerList) do
		if Other.Type == Entry.Type and Other.ExpiresAt == nil then
			Slot += 1
			if Position == Index then
				return Slot
			end
		end
	end

	return nil
end

local function GetMenuConfig()
	return WorkerConfig.Menu
end

local function GetRootPart()
	local Character = LocalPlayer.Character
	return Character and Character:FindFirstChild("HumanoidRootPart")
end

-- Both panels are SIBLINGS of the menu under GameUI, not children of it. The configure panel used to be
-- nested, which made the two impossible to show independently: hiding the menu hid the panel with it.
local function ResolveNamedPanel(Name)
	local Existing = PanelRefs[Name]
	if Existing and Existing.Parent then
		return Existing
	end

	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local GameUI = PlayerGui:WaitForChild("GameUI", 15)
	PanelRefs[Name] = GameUI and GameUI:FindFirstChild(Name)
	return PanelRefs[Name]
end

local function ResolvePanel()
	return ResolveNamedPanel(GetMenuConfig().ConfigurePanelName or "ConfigurePanel")
end

local function ResolveHirePanel()
	return ResolveNamedPanel(GetMenuConfig().HirePanelName or "HirePanel")
end

-- Buttonize scales its target, and how it does that depends on what you hand it: a UIScale gets its
-- Scale tweened, anything else gets its SIZE tweened from whatever size it had when Buttonize ran.
--
-- Every card and button in this menu authors a UIScale for exactly this reason, and handing over the
-- FRAME instead is what made hovering shrink things. The templates are authored 100x100, LayoutSections
-- then resizes each card to a measured pixel size (~150), and Buttonize had already captured the 100 -
-- so hovering tweened a 150px card down to 110. Scaling the UIScale is immune to the relayout.
local function Buttonize(Detect, Frame)
	if not Detect or not Frame then
		return
	end

	MenuController.Buttonize(Detect, Frame:FindFirstChildOfClass("UIScale") or Frame)
end

local function ResolveMenu()
	if Menu and Menu.Parent then
		return Menu
	end

	local Config = GetMenuConfig()
	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local GameUI = PlayerGui:WaitForChild("GameUI", 15)
	Menu = GameUI and GameUI:FindFirstChild(Config.MenuName or "WorkersMenu")
	return Menu
end

-- ---------------------------------------------------------------------------------------------
-- Roster
-- ---------------------------------------------------------------------------------------------

-- A worker's type is SAVED on the worker, so this is a lookup rather than an assumption. Falls back to
-- the default type only for a roster entry whose type has since been dropped from the catalog.
local function GetTypeForIndex(Index)
	local Entry = WorkerList[Index]
	return (Entry and WorkerUtils.GetType(Entry.Type)) or WorkerUtils.GetDefaultType()
end

local function GetTargetForIndex(Index)
	local Entry = WorkerList[Index]
	if not Entry then
		return nil
	end

	local Definition = GetTypeForIndex(Index)
	if Definition and WorkerUtils.IsValidTarget(Definition.Id, Entry.Target) then
		return Entry.Target
	end

	return Definition and WorkerUtils.GetDefaultTarget(Definition.Id) or nil
end

-- Each worker carries its OWN level, so every readout takes an index. There is no crew level to fall
-- back on: upgrading the worker whose panel is open raises that worker and nothing else.
local function GetLevelForIndex(Index)
	local Entry = WorkerList[Index]
	return Entry and math.max(1, math.floor(tonumber(Entry.Level) or 1)) or 1
end

local function FormatCash(Amount)
	return "$" .. ValueFormatUtils.FormatCompactNumber(Amount)
end

-- Every path that changes state goes through here: the server is asked, and the roster is rebuilt from
-- what it returns. Nothing is applied locally first, so the menu can never show a hire or a target the
-- server refused.
local function ApplyResult(Result)
	if type(Result) ~= "table" or not Result.Ok then
		return false
	end

	if type(Result.Workers) == "table" then
		WorkerList = Result.Workers
	end

	BuildRoster()
	return true
end

local function SendTarget(Index, ItemName)
	if not TargetRemote or not ItemName then
		return false
	end

	local Ok, Result = pcall(function()
		return TargetRemote:InvokeServer(Index, ItemName)
	end)

	return Ok and ApplyResult(Result)
end

-- Level reads at the TOP of the panel; the upgrade button shows what the NEXT level costs. Both are
-- filled from one place so they cannot drift apart, and both come from WorkerUtils rather than being
-- recomputed here, so the cost curve and the level cap live in exactly one file. Both describe the ONE
-- worker whose panel is open.
local function RefreshUpgradeReadout()
	if not Menu then
		return
	end

	local Panel = ResolvePanel()
	if not Panel or not ConfigureIndex then
		return
	end

	local Level = GetLevelForIndex(ConfigureIndex)

	local LevelLabel = Panel:FindFirstChild("LevelLabel")
	if LevelLabel then
		LevelLabel.Text = "LVL. " .. tostring(Level)
	end

	local Footer = Panel:FindFirstChild("Footer")
	local Upgrade = Footer and Footer:FindFirstChild("UpgradeButton")
	local Cost = Upgrade and Upgrade:FindFirstChild("Cost")
	if not Cost then
		return
	end

	local Amount = WorkerUtils.GetUpgradeCost(Level, LocalPlayer)
	if Amount then
		Cost.Text = FormatCash(Amount)
	else
		-- nil means the crew is at MaxLevel, so there is nothing left to buy.
		Cost.Text = "MAX"
	end
end

local function OpenConfigure(Index)
	local Panel = ResolvePanel()
	local Templates = Menu.Inner:FindFirstChild("Templates")
	local Option = Templates and Templates:FindFirstChild("OptionTemplate")
	local Hold = Panel and Panel:FindFirstChild("Hold")
	if not Panel or not Option or not Hold then
		return
	end

	-- The worker's OWN type decides which options exist, so a miner's panel offers ore and a
	-- lumberjack's offers wood.
	local Definition = GetTypeForIndex(Index)
	if not Definition then
		return
	end

	-- The authored header, kept in its authored style and only given the worker's number, so the panel
	-- says which of five it is editing.
	--
	-- THE SLOT, not the global roster index, so it agrees with the card that opened it.
	local Header = Panel:FindFirstChild("Header")
	if Header and Header:IsA("TextLabel") then
		Header.Text = "CONFIGURE #" .. tostring(SlotNumberOf(Index) or Index)
	end

	for _, Child in ipairs(Hold:GetChildren()) do
		if not Child:IsA("UIComponent") then
			Child:Destroy()
		end
	end

	local Current = GetTargetForIndex(Index)

	-- Only on a FRESH open. OpenConfigure re-enters itself after a pick to redraw the checks, and
	-- recapturing there would overwrite the echo with the pre-click target and bounce the tick back.
	if ConfigureIndex ~= Index then
		ConfigureIndex = Index
		ConfigurePending = Current
	end

	-- Locked targets are skipped entirely rather than shown greyed. A worker sent after a material
	-- the player cannot gather yet would simply stand idle, so offering it at all is worse than not
	-- showing it. The server refuses these too; this is only the presentation.
	local Unlocked = PlayerDataClient.Get("MaterialsUnlocked")
	local function IsTargetAvailable(Item)
		if not WorkerUtils.TargetRequiresUnlock(Definition.Id, Item) then
			return true
		end
		return typeof(Unlocked) == "table" and table.find(Unlocked, Item) ~= nil
	end

	for TargetIndex, Target in ipairs(Definition.Targets or {}) do
		if not IsTargetAvailable(Target.Item) or not MaterialExistsInGame(Target.Item) then
			continue
		end

		-- TOOL-GATED TARGETS ARE SHOWN GREYED, WITH WHAT THEY NEED (v3.9.476) [Marc: yes to "showing them
		-- greyed out with 'Needs Axe 3'"]. The live error report had workers idling for up to sixteen minutes
		-- on targets like these. Unlike a LOCKED material above, which stays hidden, the player already has
		-- this one - hiding it would read as missing - so the tile names the tool level that opens it and a
		-- press explains rather than sending. WorkerService.SetTarget refuses it as well ("ToolTooLow").
		local GateTool, GateLevel = WorkerUtils.GetTargetToolGate(LocalPlayer, Target.Item)

		local Tile = Option:Clone()
		Tile.Name = Target.Item
		Tile.LayoutOrder = TargetIndex
		Tile.Visible = true
		Tile.Parent = Hold

		-- Through GetTargetIcon, never Target.Icon: that field is an optional OVERRIDE and is absent for
		-- every target now, so reading it directly renders an empty square.
		local Icon = Tile:FindFirstChild("Icon")
		if Icon then
			Icon.Image = WorkerUtils.GetTargetIcon(Definition.Id, Target.Item)
		end

		local Label = Tile:FindFirstChild("Label")
		if Label then
			Label.Text = Target.Label or Target.Item
		end

		if GateTool then
			if Icon then
				Icon.ImageColor3 = Color3.fromRGB(120, 120, 120)
				Icon.ImageTransparency = 0.3
			end
			if Label then
				Label.Text = string.format("Needs %s %d", GateTool, GateLevel)
				Label.TextColor3 = Color3.fromRGB(255, 140, 140)
			end
		end

		local Check = Tile:FindFirstChild("Check")
		if Check then
			-- Follows the echo, so the tick moves on the frame you click rather than when the server
			-- replies. Falls back to the live target once the echo is dropped.
			Check.Visible = (Target.Item == (ConfigurePending or Current))
		end

		local Button = Tile:FindFirstChild("ActualButton")
		if Button then
			Buttonize(Button, Tile)
			Button.Activated:Connect(function()
				-- APPLIED ON CLICK, by request: picking a resource IS the confirmation. DONE and BACK are
				-- navigation only. 3.2.2 made this pending-until-DONE; 3.2.5 puts it back deliberately.
				-- Already on it: nothing to send, and the tick is already where it belongs.
				if Target.Item == GetTargetForIndex(Index) then
					return
				end

				-- Greyed: say what it needs and where to get it, in the same words the worker's own toast uses.
				if GateTool then
					Notify.Error(string.format("Your %s need %s Level %d for %s",
						tostring(Definition.Title or "Workers"), GateTool, GateLevel, tostring(Target.Label or Target.Item)))
					local Settings = ResourceNodeCatalog.Settings or {}
					Notify.Info(string.format(Settings.UpgradeHintText or "Upgrade your %s at the Upgrade Station", GateTool),
						Settings.UpgradeHintColour or Color3.fromRGB(255, 220, 90))
					return
				end

				-- Echo first and redraw, so the tick moves on THIS frame - SendTarget yields on the remote.
				ConfigurePending = Target.Item
				OpenConfigure(Index)

				-- Only the refusal needs handling: on success ApplyResult rebuilds WorkerList, so the live
				-- target already agrees with the echo. Guarded because the panel may have been closed or
				-- pointed at another worker while the remote was in flight.
				if not SendTarget(Index, Target.Item) then
					if ConfigureIndex == Index and ConfigurePending == Target.Item then
						ConfigurePending = nil
						OpenConfigure(Index)
					end
				end
			end)
		end
	end

	RefreshUpgradeReadout()

	-- One at a time: the panel replaces the roster rather than stacking on top of it.
	if Menu then
		Menu.Visible = false
	end
	Panel.Visible = true
	LayoutSections()
end

-- ---------------------------------------------------------------------------------------------
-- Hire
-- ---------------------------------------------------------------------------------------------

-- The hire panel is a clone of the configure panel, so it inherits the same shell, header treatment and
-- footer styling. Clicking a "+" slot opens this instead of buying immediately: the point is that the
-- price is on screen and confirmed, not deducted by a single click on a card that never said a number.
function OpenHire(TypeId, SlotNumber)
	local Panel = ResolveHirePanel()
	local Templates = Menu and Menu.Inner:FindFirstChild("Templates")
	local Option = Templates and Templates:FindFirstChild("OptionTemplate")
	local Hold = Panel and Panel:FindFirstChild("Hold")
	local Definition = WorkerUtils.GetType(TypeId)
	if not Panel or not Option or not Hold or not Definition then
		return
	end

	HireTypeId = TypeId
	HireSlotNumber = SlotNumber

	local SlotLabel = Panel:FindFirstChild("SlotLabel")
	if SlotLabel then
		SlotLabel.Text = "#" .. tostring(SlotNumber)
	end

	for _, Child in ipairs(Hold:GetChildren()) do
		if not Child:IsA("UIComponent") then
			Child:Destroy()
		end
	end

	-- One tile showing WHAT is being bought, built from the same OptionTemplate the configure panel
	-- uses for targets, so the two panels read as the same family.
	local Tile = Option:Clone()
	Tile.Name = Definition.Id
	Tile.Visible = true
	Tile.Parent = Hold

	-- The type's tool icon when it has one, else the resource it would start on - a panel asking you to
	-- buy something should never show an empty square, and only the lumberjack has a tool icon so far.
	local Icon = Tile:FindFirstChild("Icon")
	if Icon then
		local Image = Definition.ToolIcon
		if type(Image) ~= "string" or Image == "" then
			Image = WorkerUtils.GetTargetIcon(TypeId, WorkerUtils.GetDefaultTarget(TypeId))
		end
		Icon.Image = Image
	end

	local Label = Tile:FindFirstChild("Label")
	if Label then
		Label.Text = Definition.Id
	end

	-- Nothing to select here; the tick belongs to the target picker.
	local Check = Tile:FindFirstChild("Check")
	if Check then
		Check.Visible = false
	end

	local Footer = Panel:FindFirstChild("Footer")
	local Hire = Footer and Footer:FindFirstChild("HireButton")
	local Cost = Hire and Hire:FindFirstChild("Cost")
	if Cost then
		local Amount = WorkerUtils.GetHireCost(WorkerUtils.CountOfType({ Workers = WorkerList }, TypeId), TypeId, LocalPlayer)

		-- PRICED OFF THE NUMBER, NOT OFF A FLAG [Marc, v3.9.106: "for the first workers instead of
		-- displaying 0 for the price can you make it say FREE"].
		--
		-- This used to read "FREE" only while WorkerConfig.FreeHiring was true - a testing flag that was
		-- turned OFF when the economy was priced. So the branch stopped firing, and the first worker of
		-- every type fell through to FormatCash(0) and advertised itself as "$0".
		--
		-- ZERO IS TRUTHY IN LUA, which is what let it past `elseif Amount then` without anyone noticing:
		-- that test was written to catch nil (the cap) and happily accepts 0 alongside every real price.
		--
		-- HireCosts[1] IS 0 BY DESIGN - the hut's free worker fills slot 1 - so this is not a
		-- misconfiguration to correct, it is a real price that needs saying properly.
		--
		-- Reading the amount itself also covers the cases the flag never did: /creative waives costs, and
		-- any future free tier is described correctly the moment it exists rather than when somebody
		-- remembers to add a branch.
		if Amount == nil then
			Cost.Text = "FULL"
		elseif Amount <= 0 then
			Cost.Text = "FREE"
		else
			Cost.Text = FormatCash(Amount)
		end
	end

	if Menu then
		Menu.Visible = false
	end
	Panel.Visible = true
	LayoutSections()
end

-- Cards are sized in PIXELS from the measured container width rather than in scale, so they stay
-- square at any panel size and match the merchant's slot proportions. Scale-only sizing inside a
-- vertical AutomaticSize stack goes circular - the merchant hit the same problem in v0.6.2.
local CARD_FRACTION = 0.185
local TITLE_HEIGHT = 38
local CARD_GAP = 10

-- The configure/hire tile row's spacing, as fractions of the row's height. See LayoutSections.
local OPTION_BAR_FRACTION = 6 / 144
local OPTION_GAP_FRACTION = 12 / 144
local HookedOptionRows = setmetatable({}, { __mode = "k" })
local HookedRosterScrolls = setmetatable({}, { __mode = "k" })
-- Real pixels kept clear at each end of a roster row, on top of the scrollbar. See LayoutSections.
local ROSTER_EDGE_GAP = 3
local LayoutOptionRow

local function GetUIScaleProduct(Gui)
	local Product = 1
	local Current = Gui
	while Current and Current:IsA("GuiBase2d") do
		local Scale = Current:FindFirstChildOfClass("UIScale")
		if Scale and Scale.Scale > 0 then
			Product *= Scale.Scale
		end
		Current = Current.Parent
	end
	return Product
end

function LayoutSections()
	if not Menu then
		return
	end

	local Scroll = Menu.Inner:FindFirstChild("ScrollingFrame")
	local Hold = Scroll and Scroll:FindFirstChild("Hold")
	if not Hold then
		return
	end

	-- Re-laid out when the roster's scroll changes size (v3.9.281): a phone rotated, a window resized.
	-- Hooked on the SCROLL, which nothing here writes to, so it cannot feed back into itself.
	if not HookedRosterScrolls[Scroll] then
		HookedRosterScrolls[Scroll] = true
		Scroll:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			task.defer(LayoutSections)
		end)
	end

	-- UNSCALED PIXELS (v3.9.282) [Marc: "does this happen in console too"]. On console PlatformUiScaler
	-- gives every menu a UIScale of 1.15, so AbsoluteSize already carries it - and the card sizes written
	-- below are scaled AGAIN by the same UIScale. MEASURED at a 1920x1080 TV: the roster ran 59.7px past
	-- the scrollbar. Dividing the scale out makes every number here layout-space, as LayoutOptionRow does.
	local Width = Hold.AbsoluteSize.X / GetUIScaleProduct(Hold)
	if Width <= 0 then
		return
	end

	-- THE ROW MUST FIT BESIDE THE SCROLLBAR (v3.9.281) [Marc: "any other UIs where this issue happens?"
	-- after the Exclusive Shop clip]. Five cards at CARD_FRACTION plus the list's FIXED 10px gaps came to
	-- ~406px, against a ~396px roster on a landscape phone (844x390, phone profile 1.35 / 0.8): the row
	-- was wider than the list, trimmed on both sides, and the 6px bar covered more on the right. The card
	-- is now the authored fraction OR whatever fits beside the bar, whichever is smaller - so a PC, where
	-- the row has 12px to spare, is unchanged.
	local MostCards, Gap = 0, CARD_GAP
	for _, Section in ipairs(Hold:GetChildren()) do
		local Cards = Section:IsA("Frame") and Section:FindFirstChild("Cards")
		if Cards then
			local Count = 0
			for _, Card in ipairs(Cards:GetChildren()) do
				if Card:IsA("Frame") and Card.Visible then
					Count += 1
				end
			end
			MostCards = math.max(MostCards, Count)
			local List = Cards:FindFirstChildOfClass("UIListLayout")
			if List then
				Gap = List.Padding.Offset
			end
		end
	end
	local Room = Width - Scroll.ScrollBarThickness - ROSTER_EDGE_GAP * 2
	local Fit = MostCards > 0 and (Room - Gap * (MostCards - 1)) / MostCards or math.huge
	local CardSize = math.max(1, math.floor(math.min(Width * CARD_FRACTION, Fit)))

	for _, Section in ipairs(Hold:GetChildren()) do
		if Section:IsA("Frame") then
			Section.Size = UDim2.new(1, 0, 0, CardSize + TITLE_HEIGHT + CARD_GAP)

			local Cards = Section:FindFirstChild("Cards")
			if Cards then
				for _, Card in ipairs(Cards:GetChildren()) do
					if Card:IsA("Frame") then
						Card.Size = UDim2.fromOffset(CardSize, CardSize)
					end
				end
			end
		end
	end

	-- Both panels lay their tiles out the same way, since the hire panel is a clone of the configure one.
	for _, Panel in ipairs({ ResolvePanel(), ResolveHirePanel() }) do
		local OptionHold = Panel and Panel:FindFirstChild("Hold")
		if OptionHold then
			LayoutOptionRow(OptionHold)

			-- RE-LAID OUT WHENEVER THE ROW CHANGES SIZE (v3.9.273). The panel animates its size open, so a
			-- layout run at open measured it mid-animation (130px tiles in a 144px row), and a phone rotated
			-- or a window resized with it up kept stale sizes. Hooked once per Hold instance; the row's own
			-- size never depends on its tiles, so this cannot feed back into itself.
			if not HookedOptionRows[OptionHold] then
				HookedOptionRows[OptionHold] = true
				OptionHold:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
					LayoutOptionRow(OptionHold)
				end)
				OptionHold.Destroying:Connect(function()
					HookedOptionRows[OptionHold] = nil
				end)

				-- LayoutController rescales the row's padding AFTER a resize (its pass is debounced 0.1s), so
				-- the tiles are re-fitted when it lands - otherwise growing the window kept the old, smaller
				-- padding in the sum and the tiles came out a few px too tall for the row.
				local Padding = OptionHold:FindFirstChildOfClass("UIPadding")
				if Padding then
					for _, Side in ipairs({ "PaddingTop", "PaddingBottom" }) do
						Padding:GetPropertyChangedSignal(Side):Connect(function()
							LayoutOptionRow(OptionHold)
						end)
					end
				end
			end
		end
	end
end

function LayoutOptionRow(OptionHold)
	-- THE ROW SCROLLS SIDEWAYS (v3.9.272) [Marc: "could be good if we had a scrolling frame for
	-- selecting a resource"]. Square tiles sized to the row's height did not fit four across - about
	-- 796px of tiles in a 731px row at 1080p, worse on phones - and the outer ones spilled past the
	-- panel, which read as resources missing. Hold is a ScrollingFrame now, so the tile has to leave
	-- room for the scrollbar and the row's padding or its bottom is clipped.
	--
	-- THE BAR AND THE GAP SCALE WITH THE ROW (v3.9.273) [Marc: "is that scaled properly"]. Both were
	-- fixed pixels - right at 1080p (a 144px row), but on a phone, where the row is ~65px, the 6px bar
	-- and 12px gaps ate a big share of every tile. The fractions reproduce the 1080p look (6 / 12 px at
	-- 144) and shrink with the screen.
	--
	-- THE PADDING IS NOT TOUCHED HERE. LayoutController's pixel pass already scales every UIPadding by
	-- screen height, on every device; writing it here as well had the two fighting over one value. It
	-- is only READ, live, for the tile sum.
	--
	-- Measured in UNSCALED pixels: offsets set here are multiplied by any UIScale above the row, so a
	-- UIScale is divided out rather than applied twice.
	local RowHeight = OptionHold.AbsoluteSize.Y / GetUIScaleProduct(OptionHold)
	local Bar = OptionHold:IsA("ScrollingFrame") and math.max(3, math.round(RowHeight * OPTION_BAR_FRACTION)) or 0
	local Gap = math.max(4, math.round(RowHeight * OPTION_GAP_FRACTION))

	if OptionHold:IsA("ScrollingFrame") then
		OptionHold.ScrollBarThickness = Bar
	end
	local Padding = OptionHold:FindFirstChildOfClass("UIPadding")
	local List = OptionHold:FindFirstChildOfClass("UIListLayout")
	if List then
		List.Padding = UDim.new(0, Gap)
	end

	local Reserved = Bar
	if Padding then
		Reserved += Padding.PaddingTop.Offset + Padding.PaddingBottom.Offset
			+ (Padding.PaddingTop.Scale + Padding.PaddingBottom.Scale) * RowHeight
	end
	-- One px spare: AbsolutePosition rounds, and a tile measured flush against the bar overlapped it by
	-- one pixel at some sizes.
	local OptionSize = math.floor(RowHeight - Reserved) - 1
	local TileCount = 0
	for _, Tile in ipairs(OptionHold:GetChildren()) do
		if Tile:IsA("Frame") and OptionSize > 0 then
			Tile.Size = UDim2.fromOffset(OptionSize, OptionSize)
			if Tile.Visible then
				TileCount += 1
			end
		end
	end

	-- CENTRED ONLY WHILE IT FITS (v3.9.317) [Marc, live: "you cant scroll to logs"]. The list is
	-- authored HorizontalAlignment = Center, and a centred row WIDER than the ScrollingFrame spills past
	-- BOTH edges - the right overflow is canvas you can scroll to, the left overflow sits at negative x,
	-- which no CanvasPosition reaches. With six resources the first tile (Logs) was half off-screen and
	-- unselectable. So: centred while the tiles fit (a short list still sits in the middle), left-aligned
	-- the moment they do not, which makes every tile reachable by scrolling right.
	if List and OptionHold:IsA("ScrollingFrame") and OptionSize > 0 then
		local RowWidth = OptionHold.AbsoluteSize.X / GetUIScaleProduct(OptionHold)
		local SidePadding = 0
		if Padding then
			SidePadding = Padding.PaddingLeft.Offset + Padding.PaddingRight.Offset
				+ (Padding.PaddingLeft.Scale + Padding.PaddingRight.Scale) * RowWidth
		end
		local Needed = TileCount * OptionSize + math.max(0, TileCount - 1) * Gap + SidePadding
		local Wanted = Needed > RowWidth and Enum.HorizontalAlignment.Left or Enum.HorizontalAlignment.Center
		if List.HorizontalAlignment ~= Wanted then
			List.HorizontalAlignment = Wanted
			-- Back to the start, so the switch never leaves the view parked mid-row.
			OptionHold.CanvasPosition = Vector2.zero
		end
	end
end

-- Worker cards carry the GLOBAL roster index (their position in WorkerData.Workers), because that is
-- what SetWorkerTarget addresses. Sections are only a grouping for display - a section's third card can
-- be worker #7.
--
-- PHONE-A-WORKER GUESTS ARE NOT IN THIS MENU AT ALL. They live in the same roster because that is what
-- SyncWorkers builds rigs from - they have to be in there to exist in the world - but this menu is the
-- list of who you HIRED. A two-minute visitor shown as an occupied slot makes the item look like it
-- spent a hire, and its Configure and Upgrade buttons would be aimed at somebody about to vanish.
--
-- Filtered HERE, at the one place that decides which workers get cards, so the ipairs index stays the
-- GLOBAL roster index the server addresses. Filtering WorkerList itself would renumber everyone behind
-- the guest and point Configure at the wrong worker.
--
-- The test is "has an ExpiresAt AT ALL", not "has not expired yet" - so a guest whose time has run out
-- is gone from the menu on the same frame, without waiting for the roster to replicate again. That is
-- the other half of the bug: the card outlived the worker.
--
-- The server refuses Set Target and Upgrade on a temporary index too. This is the readable half.
local function CollectIndicesOfType(TypeId)
	local Indices = {}
	for Index, Entry in ipairs(WorkerList) do
		if Entry.Type == TypeId and Entry.ExpiresAt == nil then
			table.insert(Indices, Index)
		end
	end
	return Indices
end

function BuildRoster()
	if not Menu then
		return
	end

	local Config = GetMenuConfig()
	-- Both of these live under Inner. The Hold lookup used to skip that level, which resolved nil and
	-- made this whole function return early every time - so the roster you saw was the placeholder
	-- authored into StarterGui, never anything generated.
	local Templates = Menu.Inner:FindFirstChild("Templates")
	local Scroll = Menu.Inner:FindFirstChild("ScrollingFrame")
	local Hold = Scroll and Scroll:FindFirstChild("Hold")
	if not Templates or not Hold then
		return
	end

	local SectionTemplate = Templates:FindFirstChild("SectionTemplate")
	local CardTemplate = Templates:FindFirstChild("WorkerCardTemplate")
	local HireTemplate = Templates:FindFirstChild("HireCardTemplate")
	if not SectionTemplate or not CardTemplate or not HireTemplate then
		return
	end

	for _, Child in ipairs(Hold:GetChildren()) do
		if not Child:IsA("UIComponent") then
			Child:Destroy()
		end
	end

	local LockedLabel = Config.LockedLabel or "SOON"
	-- %s is the material's DisplayName. A separate string from LockedLabel because the two locks mean
	-- opposite things to the player: SOON is "nothing you can do", this is "here is what to go and do".
	local MaterialLockedLabel = Config.MaterialLockedLabel or "Unlock the %s"
	local LockedTransparency = tonumber(Config.LockedTransparency) or 0.55

	-- Read once for the whole rebuild rather than per section: the list is the same for every one of
	-- them, and the menu is rebuilt from scratch whenever the data changes anyway.
	local UnlockedMaterials = PlayerDataClient.Get("MaterialsUnlocked")

	for SectionIndex, Definition in ipairs(WorkerUtils.GetTypes()) do
		-- TWO WAYS A SECTION IS LOCKED, AND THEY READ DIFFERENTLY ON THE CARD.
		--
		-- Available = false is "this type is not finished yet". It never opens, there is nothing the
		-- player can do about it, so the card says SOON and leaves it there.
		--
		-- RequiresMaterial is per player and opens the moment they gather the thing, so SOON is exactly
		-- the wrong word - it reads as "not in the game yet" when the truth is "go and find some stone".
		-- MissingMaterial carries which one, and the card names it and shows its icon instead.
		--
		-- Cosmetic either way: WorkerService.Hire enforces both, and this is only the readable half.
		local Locked = Definition.Available == false
		local MissingMaterial = nil

		if not Locked and type(Definition.RequiresMaterial) == "string" and Definition.RequiresMaterial ~= "" then
			local Has = typeof(UnlockedMaterials) == "table"
				and table.find(UnlockedMaterials, Definition.RequiresMaterial) ~= nil
			if not Has then
				Locked = true
				MissingMaterial = Definition.RequiresMaterial
			end
		end

		local Owned = CollectIndicesOfType(Definition.Id)

		local Frame = SectionTemplate:Clone()
		Frame.Name = Definition.Id or ("Section" .. SectionIndex)
		Frame.LayoutOrder = SectionIndex
		Frame.Visible = true
		Frame.Parent = Hold

		local Title = Frame:FindFirstChild("Title")
		if Title then
			Title.Text = Definition.Title or Definition.Id or "Workers"
		end

		local Cards = Frame:FindFirstChild("Cards")
		if Cards then
			local Max = WorkerUtils.GetTypeMax(Definition.Id)

			for Slot = 1, Max do
				local WorkerIndex = Owned[Slot]

				if WorkerIndex then
					local Card = CardTemplate:Clone()
					Card.Name = "Worker" .. WorkerIndex
					Card.LayoutOrder = Slot
					Card.Visible = true
					Card.Parent = Cards

					-- Its OWN level, not the crew's. Upgrading worker #2 must leave #1 and #3 reading what
					-- they actually are.
					local LevelText = Card:FindFirstChild("Level")
					if LevelText then
						LevelText.Text = "Lvl." .. tostring(GetLevelForIndex(WorkerIndex))
					end

					-- THE SECTION'S SLOT, not the global roster index.
					--
					-- Slot is 1..Max within this section, which is what the player is looking at: five
					-- lumberjack places, five miner places. WorkerIndex is a position in a roster ordered
					-- by HIRE TIME across every type, so it skips as soon as a player owns two kinds -
					-- reported from a live game as "1,2,3,4,9".
					--
					-- The empty hire card beside these already labels itself with the slot, so the two
					-- disagreed inside one menu: a fourth lumberjack and the empty fifth slot could both
					-- read #5 while meaning different things. The slot is what the number always meant.
					local Number = Card:FindFirstChild("Number")
					if Number then
						Number.Text = "#" .. Slot
					end

					local Tool = Card:FindFirstChild("ToolIcon")
					if Tool then
						Tool.Image = Definition.ToolIcon or ""
					end

					-- The resource this worker is pointed at, so the card answers "what is it doing". Resolved
					-- the same way the rig's overhead badge resolves it, so a card and the worker it describes
					-- can never show different art.
					local TargetItem = GetTargetForIndex(WorkerIndex)
					local Resource = Card:FindFirstChild("ResourceIcon")
					if Resource then
						Resource.Image = WorkerUtils.GetTargetIcon(Definition.Id, TargetItem)
					end

					local Configure = Card:FindFirstChild("Configure")
					local Button = Configure and Configure:FindFirstChild("ActualButton")
					if Button then
						Buttonize(Button, Configure)
						Button.Activated:Connect(function()
							OpenConfigure(WorkerIndex)
						end)
					end
				else
					local HireSlot = HireTemplate:Clone()
					HireSlot.Name = (Locked and "Locked" or "Hire") .. Slot
					HireSlot.LayoutOrder = Slot
					HireSlot.Visible = true
					HireSlot.Parent = Cards

					local Label = HireSlot:FindFirstChild("Label")
					local Plus = HireSlot:FindFirstChild("Plus")
					local Icon = HireSlot:FindFirstChild("Icon")

					-- A locked type reuses the authored hire card rather than needing a lock badge of its
					-- own: the "+" goes, the label says so, and the whole tile dims. No handler is attached,
					-- and the server refuses the type anyway.
					if Locked then
						if Label then
							-- A material lock NAMES what is missing, because it is a thing the player can go
							-- and do. The DisplayName comes from ItemCatalog, so "Unlock the Stone" and the
							-- material row on a buy pad can never disagree about what the stuff is called.
							if MissingMaterial then
								local MaterialEntry = ItemCatalog.Items[MissingMaterial]
								local DisplayName = (MaterialEntry and MaterialEntry.DisplayName) or MissingMaterial
								Label.Text = string.format(MaterialLockedLabel, DisplayName)
							else
								Label.Text = LockedLabel
							end
						end
						if Plus then
							Plus.Visible = false
						end
						-- The material's own art stands where the "+" did. The card has stopped saying
						-- "press to hire" and started saying "bring me this", so the plus would be a lie.
						if Icon then
							local MaterialEntry = MissingMaterial and ItemCatalog.Items[MissingMaterial]
							Icon.Image = (MaterialEntry and MaterialEntry.Image) or ""
							Icon.Visible = Icon.Image ~= ""
						end
						HireSlot.BackgroundTransparency = LockedTransparency
						for _, Descendant in ipairs(HireSlot:GetDescendants()) do
							if Descendant:IsA("TextLabel") then
								Descendant.TextTransparency = LockedTransparency
							elseif Descendant:IsA("UIStroke") then
								Descendant.Transparency = LockedTransparency
							elseif Descendant:IsA("ImageLabel") then
								-- HALF the dim the rest of the tile takes. The icon is the one piece of
								-- INFORMATION on a locked card - it is the answer to "what do I need" - so
								-- it stays legible while still reading as part of a greyed-out tile.
								Descendant.ImageTransparency = LockedTransparency * 0.5
							end
						end
					else
						local Button = HireSlot:FindFirstChild("ActualButton")
						if Button then
							Buttonize(Button, HireSlot)
							-- Opens the hire panel rather than buying on the spot, so the price is something
							-- you are shown and agree to instead of money leaving on a single click.
							Button.Activated:Connect(function()
								OpenHire(Definition.Id, Slot)
							end)
						end
					end
				end
			end
		end
	end

	LayoutSections()
end

-- ---------------------------------------------------------------------------------------------
-- Open / close
-- ---------------------------------------------------------------------------------------------

local function CloseMenu()
	if not IsOpen then
		return
	end

	Notify.MenuClose()
	IsOpen = false

	-- Both panels are SIBLINGS now, so neither vanishes with the menu; close them explicitly and drop the
	-- tracking, or reopening later would still think a configure or hire session was in progress.
	local Panel = ResolvePanel()
	if Panel then
		Panel.Visible = false
	end
	ConfigureIndex = nil
	ConfigurePending = nil

	local Hire = ResolveHirePanel()
	if Hire then
		Hire.Visible = false
	end
	HireTypeId = nil
	HireSlotNumber = nil

	if not Menu or not Menu.Parent or not RestPosition then
		return
	end

	local Target = RestPosition + UDim2.fromScale(0, 0.35)
	TweenService:Create(Menu, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Position = Target }):Play()

	task.delay(0.18, function()
		if not IsOpen and Menu and Menu.Parent then
			Menu.Visible = false
			Menu.Position = RestPosition
		end
	end)
end

-- Set when the PLAYER closes the menu (DONE, or the X), cleared when they step off the pad.
--
-- The proximity heartbeat calls OpenMenu() every CHECK_INTERVAL for as long as you are standing on the
-- hut pad, so a deliberate close was reopened within a tick and read as the button doing nothing. Only
-- walking away clears it, which keeps the pad's "walk up to it and it opens" behaviour intact.
local SuppressReopen = false

local function CloseMenuByPlayer()
	SuppressReopen = true
	CloseMenu()
end

local function OpenMenu()
	if IsOpen or not ResolveMenu() or not RestPosition then
		return
	end

	IsOpen = true

	Notify.MenuOpen()
	BuildRoster()

	-- If either panel is up, leave it up and do not show the roster underneath it.
	local Panel = ResolvePanel()
	local Hire = ResolveHirePanel()
	if (Panel and Panel.Visible) or (Hire and Hire.Visible) then
		return
	end

	Menu.Position = RestPosition + UDim2.fromScale(0, 0.35)
	Menu.Visible = true
	TweenService:Create(Menu, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Position = RestPosition }):Play()
end

-- The hut tile authors its own Visual pad, separate from the Collect pad, so opening the roster never
-- competes with collecting logs.
--
-- STAND ON THE PAD - its FOOTPRINT is the button, the same contract the Collect pad and every Processing
-- and Merchant station use. It was a 12 stud radius around the pad's centre, and the Collect button
-- stands 9.56 studs away, so walking up to bank your logs was inside the menu's radius and the roster
-- opened on top of you every single time you collected. The two footprints (7 studs and 6 studs, 9.56
-- apart) do not overlap at all, so testing the box separates them outright.
-- Everything that fires on a paid worker purchase - hiring or upgrading.
--
-- At module scope rather than inside the configure wiring, so the hire handler can reach it too. The
-- two are the same moment as far as the player is concerned: money spent, crew improved.
local function CelebratePurchase(Button)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(WorkerConfig.UpgradeSoundName or "WorkerUpgrade", true)
	if Template and Template:IsA("Sound") and Button then
		local Sound = Template:Clone()
		Sound.Parent = Button
		Debris:AddItem(Sound, math.max(Sound.TimeLength, 3))
		Sound:Play()
	end

	pcall(function()
		MenuController.Sparkles(Button, WorkerConfig.UpgradeSparkleCount or 24)
	end)

	-- Over the PLAYER, so the burst follows them rather than staying at the hut.
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if Root then
		FireworkEffect.Play(Root.Position, {
			Count = WorkerConfig.FireworkCount,
			SpreadStuds = WorkerConfig.FireworkSpreadStuds,
			StaggerSeconds = WorkerConfig.FireworkStaggerSeconds,
			HeightVariance = WorkerConfig.FireworkHeightVariance,
			StartHeight = WorkerConfig.FireworkStartHeight,
			LaunchStuds = WorkerConfig.FireworkLaunchStuds,
			LaunchSeconds = WorkerConfig.FireworkLaunchSeconds,
			BurstSeconds = WorkerConfig.FireworkBurstSeconds,
			FlySeconds = WorkerConfig.FireworkFlySeconds,
		})
	end
end

-- The hut's pad part. Shared by the proximity check and the upgrade celebration, so the two cannot
-- disagree about where the station is.
local function GetHutPad()
	local Config = GetMenuConfig()
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	local LandFolder = Plot and Plot:FindFirstChild("Land")
	local Tile = LandFolder and LandFolder:FindFirstChild(WorkerConfig.HutCoords)
	if not Tile then
		return nil
	end

	for _, Descendant in ipairs(Tile:GetChildren()) do
		if Descendant.Name == (Config.PadName or "Visual") and Descendant:IsA("BasePart") then
			return Descendant
		end
	end

	return nil
end

local function IsAtHutPad()
	local Root = GetRootPart()
	if not Root then
		return false
	end

	local Config = GetMenuConfig()

	-- Through the shared lookup, so this and anything else that needs the hut agree on where it is.
	local Pad = GetHutPad()
	if not Pad then
		return false
	end

	local Margin = tonumber(Config.OpenPadMargin) or 1.5
	local Height = tonumber(Config.OpenHeightStuds) or 8
	local Local = Pad.CFrame:PointToObjectSpace(Root.Position)

	-- The pad is a flat plate a few thousandths of a stud thick, so its own height cannot be the
	-- vertical test the way the Collect column's is - a standing character's root sits ~3 up.
	return math.abs(Local.X) <= (Pad.Size.X / 2) + Margin
		and math.abs(Local.Z) <= (Pad.Size.Z / 2) + Margin
		and math.abs(Local.Y) <= Height
end

local function BindMenu()
	Menu = nil
	IsOpen = false

	if not ResolveMenu() then
		return
	end

	if not RestPosition then
		RestPosition = Menu.Position
	end

	Menu.Visible = false
	Menu.Position = RestPosition

	local Panel = ResolvePanel()
	if Panel then
		Panel.Visible = false

		local Footer = Panel:FindFirstChild("Footer")

		-- ReturnToRoster=true steps back to the worker list (BACK); false leaves the menu entirely (DONE).
		local function ClosePanel(ReturnToRoster)
			Panel.Visible = false
			ConfigureIndex = nil
			ConfigurePending = nil

			if not ReturnToRoster then
				-- Panel hidden above rather than left to CloseMenu, which early-returns when the menu is
				-- already closed - that path would strand the panel on screen.
				CloseMenuByPlayer()
				return
			end

			-- Rebuilt so a changed target shows on the card immediately, then the roster comes back.
			BuildRoster()

			-- Only reopen the roster if the player is still standing at the hut. Walking away while
			-- the panel is open should leave with everything closed, not pop the menu back up.
			if Menu and IsOpen then
				Menu.Visible = true
			end
		end

		local Done = Footer and Footer:FindFirstChild("DoneButton")
		local DoneButton = Done and Done:FindFirstChild("ActualButton")
		if DoneButton then
			Buttonize(DoneButton, Done)
			DoneButton.Activated:Connect(function()
				-- Nothing to commit here any more: the pick applied the moment the tile was clicked.
				-- DONE leaves the WHOLE menu, which is the only thing separating it from BACK. The roster
				-- is not rebuilt on the way out because OpenMenu rebuilds it on every open.
				ClosePanel(false)
			end)
		end

		local Upgrade = Footer and Footer:FindFirstChild("UpgradeButton")
		local UpgradeButton = Upgrade and Upgrade:FindFirstChild("ActualButton")
		if UpgradeButton then
			Buttonize(UpgradeButton, Upgrade)
			UpgradeButton.Activated:Connect(function()
				-- ONE worker: the index of whoever's panel is open. Without it the server would have no way
				-- to know which of five you meant, which is why it used to raise the whole crew.
				if not UpgradeRemote or not ConfigureIndex then
					return
				end

				local Index = ConfigureIndex

				-- The server owns the cost and the cap; this asks and re-reads the result.
				local Ok, Result = pcall(function()
					return UpgradeRemote:InvokeServer(Index)
				end)

				if Ok and ApplyResult(Result) then
					RefreshUpgradeReadout()
					CelebratePurchase(Upgrade)
				end
			end)
		end

		local Back = Footer and Footer:FindFirstChild("BackButton")
		local BackButton = Back and Back:FindFirstChild("ActualButton")
		if BackButton then
			Buttonize(BackButton, Back)
			BackButton.Activated:Connect(function()
				-- Steps back to the roster. NOT an undo - a pick is already on the server by the time this
				-- is reachable, so there is nothing to cancel and nothing to write back.
				ClosePanel(true)
			end)
		end
	end

	local HirePanel = ResolveHirePanel()
	if HirePanel then
		HirePanel.Visible = false

		local Footer = HirePanel:FindFirstChild("Footer")

		local function CloseHire()
			HirePanel.Visible = false
			HireTypeId = nil
			HireSlotNumber = nil
			BuildRoster()

			-- Same rule as the configure panel: only bring the roster back if the player is still at the hut.
			if Menu and IsOpen then
				Menu.Visible = true
			end
		end

		local Hire = Footer and Footer:FindFirstChild("HireButton")
		local HireButton = Hire and Hire:FindFirstChild("ActualButton")
		if HireButton then
			Buttonize(HireButton, Hire)
			HireButton.Activated:Connect(function()
				if not HireRemote or not HireTypeId then
					return
				end

				-- The server decides whether this is allowed and what it costs; this only asks.
				local TypeId = HireTypeId
				local Ok, Result = pcall(function()
					return HireRemote:InvokeServer(TypeId)
				end)

				-- Closed either way. A refusal - no money, cap reached - is not something to sit staring at
				-- a price over, and the roster it returns to is the truth about what was bought.
				-- Only on a CONFIRMED hire. ApplyResult returns falsy when the server refused, so a
				-- rejected purchase closes quietly instead of celebrating a worker that was never bought.
				if Ok and ApplyResult(Result) then
					CelebratePurchase(Hire)
				end
				CloseHire()
			end)
		end

		local Back = Footer and Footer:FindFirstChild("BackButton")
		local BackButton = Back and Back:FindFirstChild("ActualButton")
		if BackButton then
			Buttonize(BackButton, Back)
			BackButton.Activated:Connect(CloseHire)
		end
	end

	local Close = Menu:FindFirstChild("Close")
	if Close then
		MenuController.Buttonize(Close, Close)
		Close.Activated:Connect(CloseMenuByPlayer)
	end
end

function WorkerMenuController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Config = GetMenuConfig()
	if not Config or Config.Enabled == false then
		return
	end

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Workers = Communication:WaitForChild("GAME"):WaitForChild("Workers")
		HireRemote = Workers:FindFirstChild("HireWorker")
		UpgradeRemote = Workers:FindFirstChild("UpgradeWorker")
		TargetRemote = Workers:FindFirstChild("SetWorkerTarget")

		BindMenu()

		-- WorkerData is a replicated profile key, so the roster is read from the profile rather than
		-- asked for over a remote. This is also what makes the menu correct on JOIN: the old code only
		-- ever learned the count from a successful hire, so workers you already owned were invisible.
		--
		-- MERGED, NEVER REPLACED. A replicated WorkerData update does not always carry the whole table -
		-- a deposit lands as a payload holding only Stored - and normalizing that would read as "this
		-- player owns no workers" and wipe the roster on the next log a worker banks. A payload that says
		-- nothing about the roster is no news about the roster. The FIRST read is safe either way: the
		-- proxy's cache is empty at join, so it fetches the complete value from the server.
		local function ReadWorkerData()
			local Data = PlayerDataClient.Get("WorkerData")
			if type(Data) ~= "table" then
				return
			end

			-- Levels ride ON the roster entries now, so there is nothing separate to merge - a payload
			-- carrying Workers carries every worker's level with it.
			if type(Data.Workers) == "table" or tonumber(Data.Count) then
				WorkerList = WorkerUtils.NormalizeWorkerData(Data).Workers
			end

			BuildRoster()
			RefreshUpgradeReadout()
		end

		PlayerDataClient.Start()
		ReadWorkerData()
		PlayerDataClient.BindToUpdate("WorkerData"):Connect(ReadWorkerData)

		-- A SECTION CAN UNLOCK WHILE THE MENU IS OPEN. A type gated on RequiresMaterial reads its state
		-- out of MaterialsUnlocked, which changes the first time the player gathers the thing - so
		-- without this the Miners section stayed greyed out until the roster happened to change for some
		-- unrelated reason. Rebuilds the roster, which is where the lock is decided.
		PlayerDataClient.BindToUpdate("MaterialsUnlocked"):Connect(function()
			BuildRoster()
		end)

		-- RESIZE / ROTATE (v3.9.273). Tiles are sized in pixels from the row's measured height, and that
		-- only ran on open - so a phone rotated or a window resized with a panel up kept the old sizes.
		-- Deferred so the panels have their new AbsoluteSize before they are measured.
		local function WatchViewport()
			local Camera = workspace.CurrentCamera
			if Camera then
				Camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
					task.defer(LayoutSections)
				end)
			end
		end
		WatchViewport()
		workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(WatchViewport)

		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		PlayerGui.ChildAdded:Connect(function(Child)
			if Child.Name == "GameUI" then
				task.defer(function()
					BindMenu()
					BuildRoster()
				end)
			end
		end)

		RunService.Heartbeat:Connect(function(DeltaTime)
			CheckAccumulator += DeltaTime
			if CheckAccumulator < CHECK_INTERVAL then
				return
			end
			CheckAccumulator = 0

			if Gate:ShouldBeOpen(IsAtHutPad()) then
				if not SuppressReopen then
					OpenMenu()
				end
			else
				-- Leaving the pad re-arms the menu, so walking back opens it again as it always did.
				-- "Leaving" now means leaving for longer than the gate's grace, not for a single poll.
				SuppressReopen = false
				CloseMenu()
			end
		end)
	end)
end

return WorkerMenuController
