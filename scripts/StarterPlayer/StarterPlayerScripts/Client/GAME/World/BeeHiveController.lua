-- BeeHiveController.luau
-- The BillboardGui on the Bee Hive: a bar that fills, and the CLAIM button when it is full.
--
-- DRAWS ONLY. The server owns the fill, the honey roll and the boost entirely; this asks and renders
-- whatever it is told. It cannot make a claim happen by drawing a full bar.
--
-- The bar is INTERPOLATED between server pushes. The server corrects it about once a second, which
-- would tick the bar forward in visible steps; advancing it locally in between and snapping to each
-- push makes it move continuously without the client ever being the authority on how full it is.
--
-- PANEL CONTRACT (Assets.GAME.Plot.2,6.BeeHivePanel.BillboardGui.Panel):
--   Title, Progress.Fill, Progress.Remaining, Claim.TextLabel, Conversion.To.Amount
-- plus a ClickDetector on the BeeHivePanel part itself.
--
-- Cloned from the processing machine's panel, so it inherits that styling - restyling it breaks
-- nothing here as long as those names survive.
--
-- API:
--   BeeHiveController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BeeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BeeConfig"))

local Notify = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("Notify"))
local FireworkEffect = require(script.Parent.Parent:WaitForChild("Effects"):WaitForChild("FireworkEffect"))
local ConsoleActivateController = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("ConsoleActivateController"))

local BeeHiveController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local ClaimRemote = nil

-- Last state the SERVER sent, and the locally advanced fraction drawn on top of it.
local Server = { Unlocked = false, Progress = 0, Remaining = 0, Claimable = false }
local Drawn = 0
local Bound = nil
local Busy = false
local RescanAccumulator = 0

-- The authored CLAIM button colour, read once per button - the first time it is seen, which is
-- before this file has ever greyed it.
--
-- It has to be REMEMBERED because greying overwrites the property it was read from: re-reading it
-- later reads back our own grey, multiplies that by 0.45 again, and the button fades to black over
-- a few seconds. A weak-keyed table is not good enough here - Luau collects the reference to a live
-- Instance, which drops the entry and starts the compounding again.
--
-- One slot, not a map: there is exactly one hive per client, and holding a single frame strongly
-- cannot grow. Re-read only when the frame itself is a different instance, i.e. the panel was
-- replaced.
local ClaimColorFrame = nil
local ClaimColorValue = nil

local function FormatTime(Seconds)
	local Total = math.max(0, math.floor(tonumber(Seconds) or 0))
	return string.format("%d:%02d", Total // 60, Total % 60)
end

-- One hive per player, so one fixed registry key - registering the new one replaces the old.
local ACTIVATE_KEY = "BeeHive"

local function GetPanelPart()
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	if not Plot then
		return nil
	end

	-- Searched recursively: the panel is authored into the 2,6 template, which is nested inside the
	-- plot folder rather than sitting directly under it.
	return Plot:FindFirstChild(BeeConfig.PanelName or "BeeHivePanel", true)
end

-- THE PANEL LIVES IN PLAYERGUI, exactly as the processors' do (ProcessorPanelController.AdoptBillboard).
--
-- The CLAIM used to be a ClickDetector on the panel part. A ClickDetector is a 3D raycast from the
-- camera, so from plenty of angles the hive model, a tree or the player's own character sat between the
-- camera and the part and ate the click - Marc: "depending on your camera angle you cant click on when
-- it collides some models". A GuiButton in a BillboardGui adopted into PlayerGui takes input on the
-- SCREEN, where nothing in the world can get in front of it.
--
-- The panel already had the button - Claim.ActualButton, a TextButton - authored and never wired. A
-- button in a WORKSPACE billboard receives no input at all, which is why it was dead.
--
-- The ClickDetector is kept: ConsoleActivateController targets it for gamepads, and a mouse click that
-- does land on the part still claims. Claim is the same function either way.
local HIVE_GUI_NAME = "BeeHivePanelGui"

local function AdoptPanel(Part)
	local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not Gui then
		return Part:FindFirstChildOfClass("BillboardGui")
	end

	local Existing = Gui:FindFirstChild(HIVE_GUI_NAME)
	if Existing and Existing:IsA("BillboardGui") then
		if Existing.Adornee == Part then
			return Existing
		end
		-- A rebuilt plot leaves the old one adorning a destroyed part, drawing nowhere. The fresh tile's
		-- own billboard is adopted below instead.
		Existing:Destroy()
	end

	local Billboard = Part:FindFirstChildOfClass("BillboardGui")
	if not Billboard then
		return nil
	end

	Billboard.Name = HIVE_GUI_NAME
	Billboard.Adornee = Part
	-- Inherited TRUE from the authored asset; in PlayerGui that would delete the panel on every death.
	Billboard.ResetOnSpawn = false
	Billboard.Parent = Gui
	return Billboard
end

local function Unbind()
	if Bound and Bound.Connection then
		Bound.Connection:Disconnect()
	end
	if Bound and Bound.ButtonConnection then
		Bound.ButtonConnection:Disconnect()
	end
	ConsoleActivateController.Unregister(ACTIVATE_KEY)
	Bound = nil
end

-- Fired from the HIVE, not the player, so the celebration happens where the thing you claimed is -
-- the same choice the merchant makes in launching from its pad rather than your feet.
--
-- Every timing comes from BeeConfig. FireworkEffect takes them as arguments precisely so the hive,
-- the merchant, plot expansion and the Mega Tree can each tune their own show.
local function PlayClaimFirework()
	if not BeeConfig.FireworkVfxName or BeeConfig.FireworkVfxName == "" then
		return
	end

	-- Launched from the hive MODEL rather than the panel part, which floats several studs above the
	-- roof - rockets starting up there would appear to come out of thin air.
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	local Hive = Plot and Plot:FindFirstChild(BeeConfig.HiveModelName or "Beehive", true)
	if not Hive then
		return
	end

	FireworkEffect.Play(Hive:GetPivot().Position, {
		AssetFolder = BeeConfig.FireworkVfxFolderName,
		AssetName = BeeConfig.FireworkVfxName,
		StartHeight = BeeConfig.FireworkStartHeight,
		LaunchStuds = BeeConfig.FireworkLaunchStuds,
		LaunchSeconds = BeeConfig.FireworkLaunchSeconds,
		BurstSeconds = BeeConfig.FireworkBurstSeconds,
		FlySeconds = BeeConfig.FireworkFlySeconds,
		Count = BeeConfig.FireworkCount,
		SpreadStuds = BeeConfig.FireworkSpreadStuds,
		StaggerSeconds = BeeConfig.FireworkStaggerSeconds,
		HeightVariance = BeeConfig.FireworkHeightVariance,
	})
end

local function Claim()
	-- Guarded rather than debounced on a timer: the invoke is a round trip, and a second press while
	-- it is in flight would ask the server to claim a hive it has already emptied.
	if Busy or not ClaimRemote then
		return
	end

	-- Clicks on a still-filling hive are dropped here rather than sent. The server would refuse them
	-- with NothingToClaim anyway, so firing was a round trip that could never succeed - and the whole
	-- board is the click target, so it collects every stray click aimed near the hive.
	--
	-- NOT a security gate. The server remains the only thing that decides whether the bar was full;
	-- this only avoids asking when we already know the answer. Worst case the client's view is one
	-- push (~1s) stale and a click is swallowed, which the next click makes good.
	if not Server.Claimable then
		return
	end

	Busy = true

	task.spawn(function()
		local Ok, Response = pcall(function()
			return ClaimRemote:InvokeServer()
		end)
		Busy = false

		if not Ok or type(Response) ~= "table" or not Response.Ok then
			return
		end

		-- Snapped empty immediately rather than waiting for the next push, so the bar reacts on the
		-- frame you press it. The server's own push corrects it a moment later either way.
		Drawn = 0
		Server.Claimable = false
		Server.Progress = 0

		local Honey = 0
		for _, Reward in ipairs(Response.Rewards or {}) do
			if Reward.Name == "Honey" then
				Honey += tonumber(Reward.Amount) or 0
			end
		end

		-- Info, not Error: this is a reward. Notify.Error would fire the refusal sound on a successful
		-- claim, which is exactly the mistake the module's header warns about.
		Notify.Info(string.format("+%d Honey", Honey))

		-- Only on a claim that actually PAID. This sits after the Ok check, so a refused claim stays
		-- quiet rather than celebrating nothing - the same rule the merchant uses for an empty sell.
		PlayClaimFirework()
	end)
end

-- Binds the CLICK, and nothing else. Every label the bar draws is looked up again each frame in
-- Step - see the note there for why they must not be cached here.
local function Bind()
	local Part = GetPanelPart()
	if not Part then
		Unbind()
		return
	end
	-- The DETECTOR is checked too, not just the part. The part can arrive on the client a moment
	-- before the ClickDetector inside it, and a bind that held only the part would be treated as
	-- current forever - leaving a hive that draws its bar but cannot be clicked.
	if Bound and Bound.Part == Part and Part.Parent and Bound.Detector.Parent == Part
		and Bound.Billboard and Bound.Billboard.Parent and Bound.ButtonConnection then
		return
	end

	Unbind()

	local Detector = Part:FindFirstChildOfClass("ClickDetector")
	if not Detector then
		return
	end

	local Billboard = AdoptPanel(Part)
	local ClaimButton = Billboard and Billboard:FindFirstChild("ActualButton", true)

	Bound = {
		Part = Part,
		Detector = Detector,
		Billboard = Billboard,
		Connection = Detector.MouseClick:Connect(Claim),
		-- Not bound yet if the panel's children have not replicated - the check at the top of Bind
		-- sees the missing connection and tries again on the next rescan.
		ButtonConnection = (ClaimButton and ClaimButton:IsA("GuiButton")) and ClaimButton.Activated:Connect(Claim) or nil,
	}

	-- A CLICKDETECTOR NEEDS A MOUSE, and a console player has none - the hive could fill up and never
	-- be claimable on a pad. Same Claim function either way, so the two routes cannot drift.
	--
	-- Only ever the LOCAL hive: Bind is only called for it, and NeutraliseForeignHive zeroes every
	-- other one's range, which is also what the activator tests before offering a target.
	ConsoleActivateController.Register(ACTIVATE_KEY, Detector, Claim)

	-- The hint, on the local hive only. Bind is never called for anyone else's, and
	-- NeutraliseForeignHive takes it back off theirs if a panel was ever built by an earlier state.
	local Panel = Billboard and Billboard:FindFirstChild("Panel")
	local ClaimFrame = Panel and Panel:FindFirstChild("Claim")
	if ClaimFrame then
		local Holder = ConsoleActivateController.AttachGlyph(ClaimFrame)
		if Holder then
			Holder.Visible = true
		end
	end
end

-- Advances the drawn fraction toward what the server last said, then paints.
local function Step(DeltaTime)
	RescanAccumulator += DeltaTime
	if RescanAccumulator >= 1 then
		RescanAccumulator = 0
		-- Plots are built as they unlock, so the panel is looked for again periodically rather than
		-- once at start - the same reason BeeController rescans for hives.
		Bind()
	end

	if not Bound or not Bound.Part.Parent then
		return
	end

	-- The ADOPTED billboard - it no longer sits under the part.
	local Billboard = Bound.Billboard
	-- Written only on a change (v3.9.472) - this runs every frame.
	if Billboard and Billboard.Enabled ~= (Server.Unlocked == true) then
		Billboard.Enabled = Server.Unlocked == true
	end
	if not Server.Unlocked then
		return
	end

	-- RESOLVED EVERY FRAME, never cached onto the bind.
	--
	-- A tile's part reaches the client before the labels inside its BillboardGui do, and
	-- /expand-island lands seventy tiles in one go - so binding very often happens while this panel
	-- is still a skeleton. Caching the labels at bind time stored nil for them, and Bind refuses to
	-- run again for a part it is already bound to, so the bar sat frozen for the rest of the
	-- session with no way back. ProcessorPanelController re-resolves for exactly this reason.
	--
	-- Cheap: these are shallow lookups on one small panel, once a frame.
	local Panel = Billboard and Billboard:FindFirstChild("Panel")
	if not Panel then
		return
	end

	local Progress = Panel:FindFirstChild("Progress")
	local Fill = Progress and Progress:FindFirstChild("Fill", true)
	local RemainingLabel = Progress and Progress:FindFirstChild("Remaining")
	local ClaimFrame = Panel:FindFirstChild("Claim")
	local ClaimLabel = ClaimFrame and ClaimFrame:FindFirstChild("TextLabel")

	if ClaimFrame and ClaimFrame ~= ClaimColorFrame then
		ClaimColorFrame = ClaimFrame
		ClaimColorValue = ClaimFrame.BackgroundColor3
	end

	local Target = math.clamp(tonumber(Server.Progress) or 0, 0, 1)

	if Server.Claimable then
		Drawn = 1
	else
		-- Advanced at the rate the bar actually fills, then never allowed to run past what the server
		-- last reported plus one push interval. Without that ceiling a stalled connection would draw a
		-- full, clickable-looking bar on a hive that is nowhere near ready.
		local Interval = math.max(1, tonumber(BeeConfig.FillSeconds) or 1)
		local Ceiling = math.min(1, Target + ((tonumber(BeeConfig.PushSeconds) or 1) / Interval))
		Drawn = math.clamp(math.max(Drawn, Target) + (DeltaTime / Interval), 0, Ceiling)
	end

	if Fill then
		-- Written directly rather than tweened: this runs every frame, and a tween per frame would
		-- fight itself. The interpolation above is what makes it smooth.
		Fill.Size = UDim2.new(Drawn, 0, 1, 0)
	end

	if RemainingLabel then
		RemainingLabel.Text = Server.Claimable and "READY" or FormatTime(Server.Remaining - (Drawn - Target) * (tonumber(BeeConfig.FillSeconds) or 0))
	end

	if ClaimLabel then
		ClaimLabel.Text = Server.Claimable and "CLAIM" or "FILLING"
	end

	local ClaimColor = (ClaimFrame == ClaimColorFrame) and ClaimColorValue or nil
	if ClaimFrame and ClaimColor then
		-- Greyed while there is nothing to take, so the panel reads at a glance from across the plot
		-- rather than only when you walk up and read the countdown.
		--
		-- Restored to the AUTHORED colour rather than a hardcoded one, so a restyle of the button
		-- survives. Same reasoning as the processing panel.
		ClaimFrame.BackgroundColor3 = Server.Claimable
			and ClaimColor
			or Color3.new(ClaimColor.R * 0.45, ClaimColor.G * 0.45, ClaimColor.B * 0.45)
	end
end

-- SOMEBODY ELSE'S HIVE (v3.8.54), the same problem the processor panels had.
--
-- Step above only ever paints the hive it is BOUND to, and Bind only ever resolves the LOCAL player's
-- plot - so every other hive in the server sat showing whatever numbers the panel was authored with,
-- forever. A countdown that never moves and a CLAIM button that does nothing.
--
-- The panel STAYS VISIBLE, matching Marc's call on the processors: another player's island should look
-- like a working island. What is taken away is the lie and the button.
--
-- THE BAR IS EMPTIED RATHER THAN GUESSED. Their fill is not replicated to us - only the owner receives
-- HiveState - so anything drawn in that bar would be invented. An empty bar with no countdown says "not
-- yours to read"; a full one would say "go and click me".
local ForeignPanels = {}

local function NeutraliseForeignHive(Part)
	-- Inert, like the processor's. No handler is bound on this client either - Bind only ever connects
	-- the local hive - and the server checks ownership on ClaimHive, so this is the readable layer
	-- rather than the only one.
	local Detector = Part:FindFirstChildOfClass("ClickDetector")
	if Detector and Detector.MaxActivationDistance ~= 0 then
		Detector.MaxActivationDistance = 0
	end

	local Billboard = Part:FindFirstChildOfClass("BillboardGui")

	-- NOT SHOWN AT ALL NOW (Marc, v3.9.200): "remove the bee hive panel on view like how processors are
	-- currently when you visit other people's island". Supersedes the v3.8.54 "stays visible" call
	-- above, matching the processors (v3.9.198), whose panel a visitor no longer sees. The neutralising
	-- below still runs, so the panel is inert and empty even if something ever re-enables it.
	if Billboard and Billboard.Enabled then
		Billboard.Enabled = false
	end

	local Panel = Billboard and Billboard:FindFirstChild("Panel")
	if not Panel then
		return
	end

	local Progress = Panel:FindFirstChild("Progress")
	local Fill = Progress and Progress:FindFirstChild("Fill", true)
	local Empty = UDim2.new(0, 0, 1, 0)
	if Fill and Fill.Size ~= Empty then
		Fill.Size = Empty
	end

	local RemainingLabel = Progress and Progress:FindFirstChild("Remaining")
	if RemainingLabel and RemainingLabel.Text ~= "" then
		RemainingLabel.Text = ""
	end

	local ClaimFrame = Panel:FindFirstChild("Claim")
	local ClaimLabel = ClaimFrame and ClaimFrame:FindFirstChild("TextLabel")
	if ClaimLabel and ClaimLabel.Text ~= "FILLING" then
		ClaimLabel.Text = "FILLING"
	end

	-- A visitor's pad cannot claim this hive - the detector above is zeroed, so the activator never
	-- offers it - and a key hint on it would be an instruction that does nothing. Only the HOLDER is
	-- touched, leaving KeybindIconManager in charge of the image inside it.
	local KeybindHolder = ClaimFrame and ClaimFrame:FindFirstChild("KeybindHolder")
	if KeybindHolder and KeybindHolder.Visible then
		KeybindHolder.Visible = false
	end

	-- Greyed the same way Step greys an unready hive, using the authored colour captured by the local
	-- path so a restyle survives here too.
	if ClaimFrame and ClaimColorFrame and ClaimColorValue then
		local Grey = Color3.new(ClaimColorValue.R * 0.45, ClaimColorValue.G * 0.45, ClaimColorValue.B * 0.45)
		if ClaimFrame.BackgroundColor3 ~= Grey then
			ClaimFrame.BackgroundColor3 = Grey
		end
	end
end

local function RefreshForeignHives()
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	if not Plots then
		return
	end

	-- Cached per plot, because finding the panel is a RECURSIVE search of an island that can be 125
	-- tiles - far too much to repeat on a timer for every player in the server. Re-resolved only when
	-- the cached part has left that plot.
	for Plot in pairs(ForeignPanels) do
		if not Plot.Parent then
			ForeignPanels[Plot] = nil
		end
	end

	for _, Plot in ipairs(Plots:GetChildren()) do
		if Plot.Name ~= LocalPlayer.Name then
			local Part = ForeignPanels[Plot]
			if not Part or not Part:IsDescendantOf(Plot) then
				Part = Plot:FindFirstChild(BeeConfig.PanelName or "BeeHivePanel", true)
				ForeignPanels[Plot] = Part
			end

			if Part then
				NeutraliseForeignHive(Part)
			end
		end
	end
end

function BeeHiveController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if BeeConfig.Enabled == false then
		return
	end

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local BeeHive = Communication:WaitForChild("GAME"):WaitForChild("BeeHive")

	ClaimRemote = BeeHive:WaitForChild("ClaimHive")

	-- Slower than the local hive's per-frame Step: nothing on a foreign panel changes, so this only has
	-- to catch an island arriving or a hive being built.
	task.spawn(function()
		while true do
			RefreshForeignHives()
			task.wait(2)
		end
	end)

	BeeHive:WaitForChild("HiveState").OnClientEvent:Connect(function(State)
		if type(State) ~= "table" then
			return
		end
		Server = State

		-- The drawn bar is pulled BACK to the server's figure when the server is behind, but never
		-- pushed forward past it - see the ceiling in Step. A claim elsewhere (or a reset) has to be
		-- able to empty the bar.
		local Target = math.clamp(tonumber(State.Progress) or 0, 0, 1)
		if Target < Drawn then
			Drawn = Target
		end
	end)

	Bind()
	RunService.Heartbeat:Connect(Step)
end

return BeeHiveController
