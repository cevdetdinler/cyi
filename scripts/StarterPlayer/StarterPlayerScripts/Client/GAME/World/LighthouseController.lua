-- LighthouseController.luau
-- Spins the lighthouse light and handles the day/night menu.
--
-- The Spinner is a MeshPart inside the Lighthouse model on plot -4,3. It rotates about its Y axis
-- continuously, like a real lighthouse beam.
--
-- The menu opens on the E prompt and lets the player toggle between day and night.
--
-- DAY AND NIGHT ARE PER PLAYER, AND THIS IS WHERE THAT IS ENFORCED.
--
-- The preset used to be applied on the SERVER, and Lighting replicates - so one press changed the sky
-- for everybody on the server. Two people testing together fought over it.
--
-- Lighting written on a CLIENT does not replicate anywhere, so applying the preset here gives each
-- player their own sky with no per-player lighting containers and nothing to sync. The server is left
-- as a bookkeeper: it validates the mode, rate limits the press and remembers what this player chose,
-- and it no longer touches Lighting at all.
--
-- Applied LOCALLY FIRST, then reported. The sky changes on the frame you press rather than after a
-- round trip, and the remote failing cannot leave the button looking dead.
--
-- THE CHOICE SURVIVES A REJOIN. The server saves it to the profile under LighthouseMode and replicates
-- it, so Start reads it back and applies it before the player has looked around. Nothing new crosses
-- the wire for this: it rides the profile replication every other saved key already uses.
--
-- The sound and sparkles fire on the press itself rather than on a confirmation, matching how the
-- merchant tabs and the processor panel behave.
--
-- API:
--   LighthouseController.Start()
--   LighthouseController.Apply(Mode) -> boolean Ok
--   LighthouseController.GetMode() -> string

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local PlayerDataProxy = require(Shared:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("PlayerDataProxy"))
local UiSfx = require(Shared:WaitForChild("UiSfx"))
local LighthouseConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("LighthouseConfig"))

local LighthouseController = {}

local IsStarted = false
local LocalPlayer = Players.LocalPlayer
local SpinningParts = {} -- Part -> speed

-- The mode currently applied to THIS client's Lighting. Starts on Day because that is what the place
-- is authored as, matching LighthouseService.GetMode's default.
local CurrentMode = "Day"

local StoreKey = "LighthouseMode"

-- ONE cooldown shared by BOTH buttons, not one each.
--
-- Per-button would be no cooldown at all for the case that actually hurts: alternating Day/Night as
-- fast as the mouse allows never hits the same button twice, and every press swaps the Sky instance
-- in and out of Lighting and rewrites thirteen Lighting properties.
local LastPressClock = nil

-- Name -> Sky instance, whether or not it is currently parented into Lighting. Skies already in
-- Lighting are held by REFERENCE and the ones in Assets are CLONED, so nothing is taken out of
-- ReplicatedStorage and the authored sky can always be put back.
local SkyCache = {}
local SkiesCached = false

-- Split three ways because the values were read off a live Lighting setup and not all of them live on
-- Lighting. Anything in a preset that is not in one of these lists is ignored rather than written to
-- the wrong instance. Kept in step with LighthouseConfig by hand.
local LightingProperties = {
	"ClockTime",
	"Brightness",
	"EnvironmentDiffuseScale",
	"EnvironmentSpecularScale",
	"ShadowSoftness",
	"Ambient",
	"OutdoorAmbient",
	"ColorShift_Bottom",
	"ColorShift_Top",
	"FogColor",
	"FogStart",
	"FogEnd",
	"ExposureCompensation",
}

local SkyProperties = {
	"CelestialBodiesShown",
	"StarCount",
}

-- Runs once, and must run before the first swap so the sky the place was AUTHORED with is captured as
-- the Day template rather than whatever is in Lighting after a switch.
local function CacheSkies()
	if SkiesCached then
		return
	end
	SkiesCached = true

	for _, Child in ipairs(Lighting:GetChildren()) do
		if Child:IsA("Sky") and not SkyCache[Child.Name] then
			SkyCache[Child.Name] = Child
		end
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local Folder = Assets and Assets:FindFirstChild("GAME") and Assets.GAME:FindFirstChild("Lighting")
	if not Folder then
		return
	end

	for _, Child in ipairs(Folder:GetChildren()) do
		if Child:IsA("Sky") and not SkyCache[Child.Name] then
			SkyCache[Child.Name] = Child:Clone()
		end
	end
end

-- Only one Sky renders, so switching means taking the current one out. UNPARENTED, never destroyed:
-- the day sky is an instance the SERVER replicated, and destroying it locally would mean it could
-- never come back. Held in SkyCache, so switching back re-parents the same instance.
local function SwapSky(SkyName)
	local Current = Lighting:FindFirstChildOfClass("Sky")
	if not SkyName then
		return Current
	end

	if Current and Current.Name == SkyName then
		return Current
	end

	local Wanted = SkyCache[SkyName]
	if not Wanted then
		-- A missing sky must not take the rest of the preset down with it: the fog, clock and ambient
		-- still read as night even against the wrong skybox.
		warn(string.format("[LighthouseController] No cached Sky named %q - keeping the current one", SkyName))
		return Current
	end

	if Current then
		Current.Parent = nil
	end
	Wanted.Parent = Lighting

	return Wanted
end

-- Applies a preset to THIS CLIENT's Lighting only. Nothing here replicates.
function LighthouseController.Apply(Mode)
	local Preset = type(Mode) == "string" and LighthouseConfig[Mode]
	if type(Preset) ~= "table" then
		return false
	end

	CacheSkies()
	local Sky = SwapSky(Preset.SkyName)

	for _, Property in ipairs(LightingProperties) do
		local Value = Preset[Property]
		if Value ~= nil then
			-- pcall'd per property so one bad entry in the config cannot leave Lighting half applied.
			local Ok, Err = pcall(function()
				Lighting[Property] = Value
			end)
			if not Ok then
				warn(string.format("[LighthouseController] Lighting.%s rejected: %s", Property, tostring(Err)))
			end
		end
	end

	if Sky then
		for _, Property in ipairs(SkyProperties) do
			local Value = Preset[Property]
			if Value ~= nil then
				pcall(function()
					Sky[Property] = Value
				end)
			end
		end
	end

	if Preset.Saturation ~= nil then
		local ColorCorrection = Lighting:FindFirstChildOfClass("ColorCorrectionEffect")
		if ColorCorrection then
			ColorCorrection.Saturation = Preset.Saturation
		end
	end

	return true
end

-- What is applied to THIS client right now, so something that borrows Lighting can hand it back to
-- the mode the player actually chose rather than to a guess.
--
-- The Mega Tree cutscene is the caller: it runs Apply("Void") and, on teardown, Apply(GetMode()). A
-- player who was on Night has to come back to Night.
--
-- SAFE TO CALL AROUND Apply. Apply does not touch CurrentMode - only ShouldAcceptPress does, on an
-- accepted press - so borrowing Lighting cannot corrupt what this reports.
function LighthouseController.GetMode()
	return CurrentMode
end

-- Whether a press should be acted on at all.
--
-- REFUSES TWO THINGS. A press inside the cooldown, and a press asking for the mode that is already
-- applied - clicking Day while it is already day used to replay the sound, the sparkles, the sky swap
-- and the remote for no visible change. The merchant tabs already make that second call ("nothing
-- happens if it is already the open section"); this brings the lighthouse into line.
--
-- The cooldown is deliberately the SAME value LighthouseService rate limits on, so the client does not
-- honour a press the server will drop. They are separate clocks on separate machines, so network
-- jitter can still cost the server one press - harmless while GetMode has no readers, but anything
-- that starts reading it wants a margin here.
local function ShouldAcceptPress(Mode)
	if Mode == CurrentMode then
		return false
	end

	local Now = os.clock()
	if LastPressClock and Now - LastPressClock < (tonumber(LighthouseConfig.PressCooldown) or 0.25) then
		return false
	end

	LastPressClock = Now
	CurrentMode = Mode
	return true
end

-- Handed the button FRAME, not the ActualButton inside it: Sparkles emits into whatever it is given,
-- and the frame is what the player sees as the button.
--
-- Both halves are pcall'd because this is pure decoration - a missing sound or a failed emitter must
-- never stop the day/night request from going out.
local function PressFeedback(Frame)
	pcall(UiSfx.Play, LighthouseConfig.ClickSoundName or "Award_1")

	if typeof(Frame) ~= "Instance" then
		return
	end

	local Count = tonumber(LighthouseConfig.ClickSparkleCount) or 0
	if Count > 0 then
		pcall(MenuController.Sparkles, Frame, Count)
	end
end

-- Registers a lighthouse's Spinner for rotation.
--
-- Takes EITHER the Lighthouse model or the Spinner part, because the client cannot rely on getting
-- them together. Plots are built on the SERVER, so the model replicates in before its children: on
-- DescendantAdded for the model, FindFirstChild("Spinner") is frequently still nil, and the Spinner
-- arriving a moment later used to be dropped because it is not a Model. That race is why the beam
-- span on some joins and sat still on others.
local function TrackSpinner(Instance2)
	local Spinner = nil

	if Instance2:IsA("Model") and Instance2.Name == "Lighthouse" then
		Spinner = Instance2:FindFirstChild("Spinner")
	elseif Instance2:IsA("BasePart") and Instance2.Name == "Spinner" then
		-- The other half of the race: the part landing under a model that was already added.
		local Parent = Instance2.Parent
		if Parent and Parent:IsA("Model") and Parent.Name == "Lighthouse" then
			Spinner = Instance2
		end
	end

	if not Spinner or not Spinner:IsA("BasePart") or SpinningParts[Spinner] then
		return
	end

	-- Unanchored spinners are skipped outright. Driving CFrame every frame on a part physics also owns
	-- makes the two fight, and the model drifts off instead of sweeping - which is what the stray
	-- unanchored copy in Workspace does.
	if not Spinner.Anchored then
		warn(string.format("[LighthouseController] %s is not anchored - not spinning it", Spinner:GetFullName()))
		return
	end

	SpinningParts[Spinner] = tonumber(LighthouseConfig.SpinDegreesPerSecond) or 15
end

-- Puts the sky back to what this player last chose, on join.
--
-- WAITS FOR THE AUTHORED SKY FIRST. Lighting's children replicate in, and CacheSkies is one-shot -
-- running it against a Lighting with no Sky in it yet caches nothing under the day sky's name, and
-- switching back from Night would then warn and keep the night sky forever. Start's own CacheSkies
-- call stays where it is, and this re-runs the capture once the sky is actually there. Re-running is
-- safe: CacheSkies only fills names it does not already hold.
--
-- Nothing happens for a player on Day, which is most of them on most joins - the place is authored
-- that way already, so applying it would be thirteen Lighting writes to change nothing.
local function RestoreSavedMode()
	for _ = 1, 50 do
		if Lighting:FindFirstChildOfClass("Sky") then
			break
		end
		task.wait(0.1)
	end

	SkiesCached = false
	CacheSkies()

	-- Straight off the replicated profile, falling back to a Get invoke if the join push has not landed
	-- yet - which is what PlayerDataProxy is for.
	local Saved = PlayerDataProxy.Get(StoreKey)
	if type(Saved) ~= "string" or type(LighthouseConfig[Saved]) ~= "table" then
		return
	end

	if Saved == CurrentMode then
		return
	end

	-- Set BEFORE the apply, so a Mega Tree cutscene borrowing Lighting during this same join hands it
	-- back to the saved mode rather than to Day.
	CurrentMode = Saved
	LighthouseController.Apply(Saved)
end

function LighthouseController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	-- Before any switch, so the sky the place was authored with is captured as the Day template.
	CacheSkies()

	-- Spawned: it waits on both the sky replicating and the profile, and neither should hold up the
	-- spinner or the menu wiring below.
	task.spawn(RestoreSavedMode)

	-- Find any lighthouse already in the world
	for _, Descendant in ipairs(workspace:GetDescendants()) do
		TrackSpinner(Descendant)
	end

	workspace.DescendantAdded:Connect(TrackSpinner)
	workspace.DescendantRemoving:Connect(function(Descendant)
		if SpinningParts[Descendant] then
			SpinningParts[Descendant] = nil
		end
	end)

	RunService.RenderStepped:Connect(function(DeltaTime)
		for Part, Speed in pairs(SpinningParts) do
			if Part.Parent then
				Part.CFrame = Part.CFrame * CFrame.Angles(0, math.rad(Speed * DeltaTime), 0)
			else
				SpinningParts[Part] = nil
			end
		end
	end)

	-- The menu, opened by the proximity prompt
	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		local Menu = GameUI and GameUI:WaitForChild("LighthouseMenu", 10)
		if not Menu then
			return
		end

		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local LighthouseFolder = Communication:WaitForChild("GAME"):WaitForChild("Lighthouse", 10)
		local SetTimeRemote = LighthouseFolder and LighthouseFolder:WaitForChild("SetTime", 10)

		-- Close button
		local Close = Menu:FindFirstChild("Close")
		if Close then
			MenuController.Buttonize(Close, Close)
			Close.Activated:Connect(function()
				Menu.Visible = false
			end)
		end

		-- Day button
		local DayButton = Menu:FindFirstChild("DayButton", true)
		local DayActual = DayButton and DayButton:FindFirstChild("ActualButton")
		if DayActual then
			-- Handed the UIScale, not the frame: Buttonize tweens Size when given a GuiObject, and these
			-- buttons are scale-sized inside a layout, so the growth would not show.
			MenuController.Buttonize(DayActual, DayButton:FindFirstChildOfClass("UIScale") or DayButton)
			DayActual.Activated:Connect(function()
				-- Checked BEFORE the feedback, so a refused press is silent rather than a sound and a
				-- sparkle burst for a sky that did not change.
				if not ShouldAcceptPress("Day") then
					return
				end

				PressFeedback(DayButton)
				-- Locally first: this is what actually changes the sky, and only for this player.
				LighthouseController.Apply("Day")
				-- The server only records the choice now. It cannot change anyone's Lighting.
				if SetTimeRemote then
					SetTimeRemote:FireServer("Day")
				end
			end)
		end

		-- Night button
		local NightButton = Menu:FindFirstChild("NightButton", true)
		local NightActual = NightButton and NightButton:FindFirstChild("ActualButton")
		if NightActual then
			MenuController.Buttonize(NightActual, NightButton:FindFirstChildOfClass("UIScale") or NightButton)
			NightActual.Activated:Connect(function()
				if not ShouldAcceptPress("Night") then
					return
				end

				PressFeedback(NightButton)
				LighthouseController.Apply("Night")
				if SetTimeRemote then
					SetTimeRemote:FireServer("Night")
				end
			end)
		end

		-- The prompt opens the menu
		-- ProximityPrompts on streamed-in tiles arrive after the controller starts, so we watch
		-- for them rather than looking once.
		local function WatchPrompts(Instance2)
			if Instance2:IsA("ProximityPrompt") and Instance2.Name == "LighthousePrompt" then
				Instance2.Triggered:Connect(function(Player)
					if Player == LocalPlayer then
						Menu.Visible = not Menu.Visible
					end
				end)
			end
		end

		for _, D in ipairs(workspace:GetDescendants()) do
			WatchPrompts(D)
		end
		workspace.DescendantAdded:Connect(WatchPrompts)
	end)
end

return LighthouseController
