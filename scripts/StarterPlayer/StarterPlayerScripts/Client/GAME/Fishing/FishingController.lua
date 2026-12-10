-- FishingController.luau
-- The rod in the player's hand: the luck bar, the cast, the bobber, the bite and the reel.
--
-- PORTED FROM "bridge to easter"'s RodRunner (kept in ServerStorage.FishingReference) and kept close
-- to it on feel - the same sine luck bar, bezier cast, rope to the rod tip, and click-against-the-pull
-- reel. What changed:
--   * the SERVER decides the catch and the bite time; this only shows them
--   * no fish shadow - the water is opaque, so the bite is the bobber's splash running continuously
--   * no bait, no multiple lines, no auto-fish, no click-targets while waiting
--     (auto-fish now exists ONLY on the AFK pad, v3.9.276 - see FishingConfig.Afk; click targets came
--     back in an earlier version)
--
-- The rod arrives on the character through the normal proximity-tool equip (stand on a 5,5 dock);
-- this watches for it rather than owning the equip.
--
-- MOBILE AND CONSOLE (v3.9.242, Marc: "how is the mobile and console support looking like for
-- fishing"). Input used to be MouseButton1 or Touch only, so:
--   CONSOLE  could not fish at all - nothing on a pad charged, cast, reeled or hit a target. Now R2,
--            the button every other world action here uses (RIVET InputService). While waiting, R2
--            hits the OLDEST live click target, since a pad has no pointer to aim with.
--   MOBILE   every camera swipe cast (a camera drag is not game-processed), and lifting ANY finger -
--            the thumbstick included - released the charge. Now a touch only starts charging once it
--            has been held still for TOUCH_HOLD_SECONDS (a quick tap still casts, like a click), a touch
--            that drags first is left to the camera, and only the input that started the charge can
--            release it. Click targets are TOUCH_TARGET_SCALE bigger on touch.
--   ALL      a one-line hint under the action ("Hold R2 to cast", "Tap fast to reel!") - there was no
--            instruction text anywhere, on any platform.
--
-- API:
--   FishingController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FishingConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("FishingConfig"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
-- For Platform ("PC" | "Mobile" | "Console", from the LAST input used) - read, never bound.
local InputService = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("Input"):WaitForChild("InputService"))
-- Replicated AchievementData, for how many fish this player has ever caught (the hint retires).
local PlayerDataClient = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("PlayerDataClient"))

local FishingController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local FishingAssets = nil
local Remotes = nil

-- One of: nil (not holding the rod), "Idle", "Charging", "Waiting", "Reeling".
local State = nil

-- Bumped whenever the current cast should be abandoned - unequip, death, a new cast. Every step of
-- a cast checks it is still the cast that started it, which is how their script cancelled too.
local CastId = 0

local Tool = nil
local Tracks = {}
local Bobber = nil
local SyncBound = false

local Released = false
local OnReelClick = nil

-- The input holding the current charge - only IT can release it (v3.9.242).
local PressInput = nil
-- A touch that has gone down but not yet proved it is a hold rather than a camera drag.
local PendingTouch = nil
-- Set while waiting for a bite: hits the oldest live click target (the pad's way to press one).
local OnTargetPress = nil

-- AFK FISHING (v3.9.276, from Timber 2). AfkCast is true for the whole of a cast the pad started -
-- no luck bar, no click targets, an automatic reel. NextAfkCast spaces the automatic casts out, and
-- OnAfkPad is the last answer of the pad check, for the hint.
local AfkCast = false
local NextAfkCast = 0
local OnAfkPad = false

local TOUCH_HOLD_SECONDS = 0.12
local TOUCH_DRAG_PIXELS = 18
local TOUCH_TARGET_SCALE = 1.5

local SYNC_NAME = "FishingRodSync"

-- ---------------------------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------------------------

local function GetUI()
	local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local Main = Gui and Gui:FindFirstChild("FishingUI")
	local Effects = Gui and Gui:FindFirstChild("FishingEffects")
	return Main and Main:FindFirstChild("Charge"), Main and Main:FindFirstChild("Reeling"),
		Effects and Effects:FindFirstChild("Panic")
end

local function GetVFXFolder()
	local Folder = workspace:FindFirstChild("FishingVFX")
	if not Folder then
		Folder = Instance.new("Folder")
		Folder.Name = "FishingVFX"
		Folder.Parent = workspace
	end
	return Folder
end

local function Bezier(T, P0, P1, P2)
	return P0:Lerp(P1, T):Lerp(P1:Lerp(P2, T), T)
end

-- THE REELING BAR'S OWN COLOURS, per bar, captured the first time it is painted.
--
-- The authored gradient is read as two halves around its split: everything below it is the winning
-- side, everything above the losing side, and each half keeps its own start and end colour. Falls
-- back to the original flat green and blue if the gradient has no split to read.
local BarColours = {}

local function GetBarColours(Gradient)
	if BarColours[Gradient] then
		return BarColours[Gradient]
	end

	local Keys = Gradient.Color.Keypoints
	local Split = nil
	for Index = 2, #Keys do
		-- The split is where two keypoints sit on (almost) the same spot with different colours.
		if Keys[Index].Time - Keys[Index - 1].Time < 0.02 and Keys[Index].Value ~= Keys[Index - 1].Value then
			Split = Index
			break
		end
	end

	local Colours
	if Split then
		Colours = {
			WinFrom = Keys[1].Value,
			WinTo = Keys[Split - 1].Value,
			LoseFrom = Keys[Split].Value,
			LoseTo = Keys[#Keys].Value,
		}
	else
		local Win, Lose = Color3.fromRGB(53, 255, 53), Color3.fromRGB(128, 179, 255)
		Colours = { WinFrom = Win, WinTo = Win, LoseFrom = Lose, LoseTo = Lose }
	end

	BarColours[Gradient] = Colours
	-- Forgotten with the bar, so a respawned UI is read afresh.
	Gradient.AncestryChanged:Connect(function(_, Parent)
		if not Parent then
			BarColours[Gradient] = nil
		end
	end)
	return Colours
end

-- The bar at a given point in the fight: the winning half from 0 up to Progress, the losing half from
-- there to the top, each still running through its own colours.
local function PaintBar(Colours, Progress)
	if Progress <= 0.001 then
		return ColorSequence.new(Colours.LoseFrom, Colours.LoseTo)
	elseif Progress >= 0.999 then
		return ColorSequence.new(Colours.WinFrom, Colours.WinTo)
	end
	local Edge = math.clamp(Progress, 0.002, 0.998)
	return ColorSequence.new({
		ColorSequenceKeypoint.new(0, Colours.WinFrom),
		ColorSequenceKeypoint.new(Edge - 0.001, Colours.WinTo),
		ColorSequenceKeypoint.new(Edge, Colours.LoseFrom),
		ColorSequenceKeypoint.new(1, Colours.LoseTo),
	})
end

-- The Clip/Fill bar their UI uses: Clip is scaled to the percentage and Fill counter-scaled so the
-- gradient stays put while the bar grows.
local function UpdateBar(Bar, Percent)
	local Clip = Bar:FindFirstChild("Clip")
	local Fill = Clip and Clip:FindFirstChild("Fill")
	if not (Clip and Fill) then
		return
	end
	Percent = math.clamp(Percent, 0, 1)
	Clip.Size = UDim2.new(1, 0, Percent, 0)
	Fill.Size = UDim2.new(1, 0, Percent == 0 and 0 or 1 / Percent, 0)
end

local function Track(Name)
	return Tracks[Name]
end

local function StopAllTracks()
	for _, T in pairs(Tracks) do
		pcall(function()
			T:Stop()
		end)
	end
end

local function GetTip()
	local Model = Tool and Tool:FindFirstChild("Model")
	local Main = Model and Model:FindFirstChild("Main")
	return Main and Main:FindFirstChild("Tip")
end

local function PlayToolSound(Name)
	local Model = Tool and Tool:FindFirstChild("Model")
	local Main = Model and Model:FindFirstChild("Main")
	local Sound = Main and Main:FindFirstChild(Name)
	if Sound and Sound:IsA("Sound") then
		Sound:Play()
	end
end

-- THE REEL SOUND LOOPS, so it has to be stopped by hand - left alone it plays forever. Stopped when the
-- fight ends and on every way a cast can be cut short.
local function StopToolSound(Name)
	local Model = Tool and Tool:FindFirstChild("Model")
	local Main = Model and Model:FindFirstChild("Main")
	local Sound = Main and Main:FindFirstChild(Name)
	if Sound and Sound:IsA("Sound") then
		Sound:Stop()
	end
end

local function SetSplash(Target, On)
	local Attachment = Target and Target:FindFirstChild("VFXAttachment")
	if not Attachment then
		return
	end
	for _, Emitter in ipairs(Attachment:GetChildren()) do
		if Emitter:IsA("ParticleEmitter") then
			Emitter.Enabled = On
		end
	end
end

local function BurstSplash(Target)
	local Attachment = Target and Target:FindFirstChild("VFXAttachment")
	if not Attachment then
		return
	end
	for _, Emitter in ipairs(Attachment:GetChildren()) do
		if Emitter:IsA("ParticleEmitter") then
			Emitter:Emit(Emitter:GetAttribute("EmitCount") or 1)
		end
	end
end

local function Unsync()
	if SyncBound then
		pcall(function()
			RunService:UnbindFromRenderStep(SYNC_NAME)
		end)
		SyncBound = false
	end
end

-- Everything the current cast put on screen, taken away. Safe to call at any point.
local function Cleanup()
	Unsync()
	StopToolSound("Reel")

	if Bobber then
		Bobber:Destroy()
		Bobber = nil
	end

	local Charge, Reeling, Panic = GetUI()
	if Charge then Charge.Visible = false end
	if Reeling then Reeling.Visible = false end
	if Panic then Panic.Visible = false end

	OnReelClick = nil
	Released = false

	-- Any click targets left behind by an abandoned wait.
	local Main = Charge and Charge.Parent
	if Main then
		for _, Child in ipairs(Main:GetChildren()) do
			if Child.Name == "ActiveClickyTarget" then
				Child:Destroy()
			end
		end
	end

	local Camera = workspace.CurrentCamera
	if Camera then
		Camera.FieldOfView = 70
	end
end

local function Abandon()
	CastId += 1
	AfkCast = false
	for _, Name in ipairs({ "Casting", "Cast", "CastIdle", "Shake", "Reeling", "Catch" }) do
		local T = Track(Name)
		if T then
			pcall(function()
				T:Stop()
			end)
		end
	end
	Cleanup()
	if State then
		State = "Idle"
	end
end

-- ---------------------------------------------------------------------------------------------
-- The catch, landing on the dock
-- ---------------------------------------------------------------------------------------------

-- How the variants look when they flop onto the dock: the model repainted, textures and surface
-- appearances cleared so the tint actually shows.
local VariantLooks = {
	Golden = { Color = Color3.fromRGB(255, 196, 40), Material = Enum.Material.Metal, Reflectance = 0.25 },
	Diamond = { Color = Color3.fromRGB(160, 230, 255), Material = Enum.Material.Glass, Reflectance = 0.35 },
}

-- "GoldenCarp" -> "Carp", "Golden"; "Carp" -> "Carp", nil.
local function SplitFishItem(ItemName)
	for _, Variant in ipairs(FishingConfig.Variants) do
		local Prefix = Variant.Prefix
		if ItemName:sub(1, #Prefix) == Prefix and FishingConfig.GetFish(ItemName:sub(#Prefix + 1)) then
			return ItemName:sub(#Prefix + 1), Prefix
		end
	end
	return ItemName, nil
end

-- THE FISH FLIES OUT ONTO THE DOCK, flops for a moment, and is gone.
--
-- Purely a show - the fish is already in the inventory by the time this plays, and nobody else sees
-- it. Runs on its own, not tied to the cast, so the player can cast again while it is still flopping.
local function FlyFishOut(ItemName, From)
	local BaseName, Variant = SplitFishItem(ItemName)
	local Models = FishingAssets and FishingAssets:FindFirstChild("FishModels")
	local Template = Models and Models:FindFirstChild(BaseName)
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not (Template and Root and From) then
		return
	end

	local Fish = Template:Clone()
	local Look = Variant and VariantLooks[Variant]
	for _, Part in ipairs(Fish:GetDescendants()) do
		if Part:IsA("BasePart") then
			Part.Anchored = true
			Part.CanCollide = false
			Part.CanQuery = false
			Part.CanTouch = false
			if Look then
				Part.Color = Look.Color
				Part.Material = Look.Material
				Part.Reflectance = Look.Reflectance
				if Part:IsA("MeshPart") then
					Part.TextureID = ""
				end
			end
		elseif Look and Part:IsA("SurfaceAppearance") then
			Part:Destroy()
		end
	end

	local _, Size = Fish:GetBoundingBox()
	local HalfHeight = Size.Y / 2

	-- WHERE IT LANDS: beside the player - left or right, picked at random each catch - and a touch
	-- back from them, toward the dock rather than the water.
	--
	-- Beside rather than behind, so a player facing the water still sees it land. The small step back
	-- keeps it on the planks for someone standing right at the dock's edge; landing toward the water
	-- used to put it out over the ocean.
	local Toward = Vector3.new(From.X - Root.Position.X, 0, From.Z - Root.Position.Z)
	Toward = Toward.Magnitude > 0.1 and Toward.Unit or Root.CFrame.LookVector
	local Side = Toward:Cross(Vector3.yAxis) * (math.random(0, 1) == 0 and -1 or 1)
	local Spot = Root.Position + Side * 3 - Toward * 1

	-- The floor under that spot, IGNORING the ocean, so a spot at the dock's edge still finds planks
	-- rather than the water surface. With nothing found, the player's own feet are the floor.
	local Ocean = workspace:FindFirstChild(FishingConfig.OceanPartName or "OceanTop", true)
	local Humanoid = Character:FindFirstChildOfClass("Humanoid")
	local Feet = Root.Position.Y - Root.Size.Y / 2 - (Humanoid and Humanoid.HipHeight or 2)

	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Exclude
	Params.FilterDescendantsInstances = { Character, GetVFXFolder(), Fish, Ocean }
	local Floor = workspace:Raycast(Spot + Vector3.new(0, 6, 0), Vector3.new(0, -20, 0), Params)

	-- A hit far below the player's feet is the seabed or a lower terrace, not the dock they are on.
	local FloorY = (Floor and math.abs(Floor.Position.Y - Feet) < 4) and Floor.Position.Y or Feet
	local Landing = Vector3.new(Spot.X, FloorY + HalfHeight, Spot.Z)

	local Facing = CFrame.lookAt(Vector3.zero, Toward)
	Fish:PivotTo(CFrame.new(From) * Facing)
	Fish.Parent = GetVFXFolder()

	task.spawn(function()
		-- 1. OUT OF THE WATER: a high arc, tumbling end over end.
		local Peak = From:Lerp(Landing, 0.5) + Vector3.new(0, 10, 0)
		local Flight = 0
		while Flight < 1 and Fish.Parent do
			Flight = math.min(1, Flight + RunService.RenderStepped:Wait() / 0.6)
			local Spin = CFrame.Angles(Flight * math.pi * 3, 0, 0)
			Fish:PivotTo(CFrame.new(Bezier(Flight, From, Peak, Landing)) * Facing * Spin)
		end

		-- 2. ON THE DOCK: lying on its side, flopping a couple of times.
		local Lying = CFrame.new(Landing) * Facing * CFrame.Angles(0, 0, math.rad(90))
		local Flops = 0
		while Flops < 1.2 and Fish.Parent do
			Flops = math.min(1.2, Flops + RunService.RenderStepped:Wait())
			local Hop = math.abs(math.sin(Flops * math.pi * 3)) * (1.2 - Flops) * 1.5
			local Wiggle = math.sin(Flops * math.pi * 8) * math.rad(25) * (1.2 - Flops)
			Fish:PivotTo(Lying * CFrame.new(Hop, 0, 0) * CFrame.Angles(0, Wiggle, 0))
		end

		-- 3. GONE: shrinks away, as the loot banner takes over.
		local Shrink = 1
		local Start = Fish:GetScale()
		while Shrink > 0.05 and Fish.Parent do
			Shrink = math.max(0.05, Shrink - RunService.RenderStepped:Wait() / 0.3)
			pcall(function()
				Fish:ScaleTo(Start * Shrink)
			end)
			Fish:PivotTo(Lying)
		end

		Fish:Destroy()
	end)
end

-- ---------------------------------------------------------------------------------------------
-- The cast
-- ---------------------------------------------------------------------------------------------

-- AfkZone: the pad that started this cast, or nil for a cast the player started by hand.
local function Cast(AfkZone)
	if State ~= "Idle" then
		return
	end
	local IsAfk = typeof(AfkZone) == "Instance"
	local AfkSettings = FishingConfig.Afk or {}

	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	local Charge, ReelingUI, Panic = GetUI()
	if not (Root and Charge and ReelingUI and Panic) then
		return
	end

	CastId += 1
	local MyCast = CastId
	local function Current()
		return MyCast == CastId and State ~= nil
	end

	-- 1. THE LUCK BAR. A sine swing; where the player lets go is their luck, 0 to 1.
	-- AN AFK CAST HAS NO BAR: a fixed luck, released at once (the server applies the same value anyway).
	State = "Charging"
	AfkCast = IsAfk
	Released = IsAfk
	Charge.Visible = not IsAfk
	local LuckLabel = Charge:FindFirstChild("Luck")

	local Frequency = 2
	local StartTime = os.clock()
	local Accuracy = IsAfk and math.clamp(tonumber(AfkSettings.Luck) or 0.5, 0, 1) or 0

	local ChargeConnection = IsAfk and { Disconnect = function() end } or RunService.RenderStepped:Connect(function()
		local Elapsed = (os.clock() - StartTime) / 3
		Accuracy = (math.sin(2 * math.pi * Frequency * Elapsed - math.pi / 2) + 1) / 2
		if Accuracy >= 1 then
			StartTime = os.clock()
		end

		UpdateBar(Charge, Accuracy)
		if LuckLabel then
			local Scale = LuckLabel:FindFirstChildOfClass("UIScale")
			if Scale then
				Scale.Scale = 0.3 + Accuracy * 0.7
			end
			LuckLabel.Text = "x" .. (math.round(Accuracy * 100) / 10) .. " Luck"
			LuckLabel.Position = UDim2.fromScale(LuckLabel.Position.X.Scale, 1 - Accuracy)
		end
	end)

	if Track("Casting") then Track("Casting"):Play() end

	repeat
		task.wait()
	until Released or not Current()

	ChargeConnection:Disconnect()
	Charge.Visible = false
	if not Current() then
		return
	end

	-- 2. WATER IN FRONT? Checked before anything is thrown, like theirs.
	local Ocean = workspace:FindFirstChild(FishingConfig.OceanPartName or "OceanTop", true)
	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Exclude
	Params.FilterDescendantsInstances = { Character, GetVFXFolder() }
	-- An AFK cast goes the way the PAD faces, and turns the player to face it, so where they happen to
	-- be looking never decides whether there is water in front.
	local Direction = Root.CFrame.LookVector
	if IsAfk then
		local Look = AfkZone.CFrame.LookVector
		local Flat = Vector3.new(Look.X, 0, Look.Z)
		if Flat.Magnitude > 0.01 then
			Direction = Flat.Unit
			Root.CFrame = CFrame.lookAt(Root.Position, Root.Position + Direction)
		end
	end
	local Origin = Root.Position + Direction * 15
	local Hit = workspace:Raycast(Origin, Vector3.new(0, -40, 0), Params)

	if not Hit or Hit.Instance ~= Ocean then
		if Track("Casting") then Track("Casting"):Stop() end
		pcall(function()
			ToastsService:SpawnNotification(FishingConfig.Text.NoWater, 2)
		end)
		if IsAfk then
			NextAfkCast = os.clock() + (tonumber(AfkSettings.RetrySeconds) or 10)
			AfkCast = false
		end
		State = "Idle"
		return
	end

	local Landing = Vector3.new(Hit.Position.X, Hit.Position.Y + 0.2, Hit.Position.Z)
		+ Vector3.new(math.random(-15, 15) / 10, 0, math.random(-15, 15) / 10)

	-- 3. ASK THE SERVER. It checks the dock and the water, rolls the catch, and says how long until
	-- the bite and how hard it pulls. Asked now, while the cast animation plays, so there is no pause.
	local CastAt = os.clock()
	local Answer
	task.spawn(function()
		local Ok, Result = pcall(function()
			return Remotes.Cast:InvokeServer(Accuracy, Landing)
		end)
		Answer = (Ok and type(Result) == "table") and Result or { Ok = false }
	end)

	if Track("Casting") then Track("Casting"):Stop() end
	if Track("Cast") then Track("Cast"):Play() end
	if Track("CastIdle") then
		Track("CastIdle").Looped = true
		Track("CastIdle"):Play()
	end
	PlayToolSound("Cast")

	-- The luck rating pops up over the player - Perfect, Amazing, Good, Okay, Bad.
	-- NOT ON AN AFK CAST (v3.9.277, Marc: "remove the Okay text that spawns"): nobody released the bar,
	-- so a rating of the fixed AFK luck popping up every cast is just noise.
	local Rating = Accuracy >= 0.995 and "Perfect" or Accuracy >= 0.85 and "Amazing"
		or Accuracy >= 0.65 and "Good" or Accuracy >= 0.45 and "Okay" or "Bad"
	local RatingTemplate = not IsAfk and FishingAssets.VFX:FindFirstChild("FishEffects")
		and FishingAssets.VFX.FishEffects:FindFirstChild(Rating)
	if RatingTemplate then
		local Popup = RatingTemplate:Clone()
		Popup.CanCollide = false
		Popup.Massless = true
		Popup.Anchored = false
		Popup.CFrame = Root.CFrame
		Popup.Parent = GetVFXFolder()
		local Weld = Instance.new("WeldConstraint")
		Weld.Part0 = Popup
		Weld.Part1 = Root
		Weld.Parent = Popup
		local Billboard = Popup:FindFirstChildOfClass("BillboardGui")
		local Group = Billboard and Billboard:FindFirstChildOfClass("CanvasGroup")
		if Billboard then
			TweenService:Create(Billboard, TweenInfo.new(0.5), { StudsOffsetWorldSpace = Vector3.new(0, 2, 0) }):Play()
		end
		if Group then
			TweenService:Create(Group, TweenInfo.new(0.5), { Rotation = math.random(1, 2) == 1 and -10 or 10 }):Play()
			task.delay(0.4, function()
				TweenService:Create(Group, TweenInfo.new(1), { GroupTransparency = 1 }):Play()
			end)
		end
		for _, D in ipairs(Popup:GetDescendants()) do
			if D:IsA("ParticleEmitter") then
				D:Emit(D:GetAttribute("EmitCount") or 1)
			end
		end
		Debris:AddItem(Popup, 3)
	end

	local CastTrack = Track("Cast")
	task.wait(CastTrack and CastTrack.Length * 0.45 or 0.4)
	if not Current() then
		return
	end

	-- 4. THE BOBBER, arcing from the rod tip to the landing spot on a line to the tip.
	local Tip = GetTip()
	if not Tip or not FishingAssets.VFX:FindFirstChild("Bobber") then
		Abandon()
		return
	end

	State = "Waiting"
	Bobber = FishingAssets.VFX.Bobber:Clone()
	-- Anchored and non-colliding: it is placed by hand every frame, and a loose one would sink or bump
	-- the player on the way out.
	for _, Part in ipairs({ Bobber, unpack(Bobber:GetDescendants()) }) do
		if Part:IsA("BasePart") then
			Part.Anchored = true
			Part.CanCollide = false
			Part.CanQuery = false
		end
	end
	Bobber.Position = Tip.WorldPosition
	Bobber.Parent = GetVFXFolder()
	SetSplash(Bobber, false)

	local Ghost = Bobber:FindFirstChild("Ghost")
	local Rope = Bobber:FindFirstChildOfClass("RopeConstraint")

	-- The line follows the tip every frame, and pulls tight while reeling.
	SyncBound = true
	RunService:BindToRenderStep(SYNC_NAME, Enum.RenderPriority.Camera.Value - 1, function()
		local T = GetTip()
		if not (Bobber and T) then
			return
		end
		if Ghost then
			Ghost.Position = T.WorldPosition
		end
		if Rope then
			Rope.Length = (State == "Reeling") and 0.1 or ((T.WorldPosition - Bobber.Position).Magnitude + 0.5)
		end
	end)

	local Start = Tip.WorldPosition
	local Middle = Start:Lerp(Landing, 0.5) + Vector3.new(0, 9, 0)
	local Flight = 0
	local Landed = false
	local FlightConnection
	FlightConnection = RunService.RenderStepped:Connect(function(Delta)
		Flight += Delta * 3
		if Bobber then
			Bobber.Position = Bezier(math.min(Flight, 1), Start, Middle, Landing)
		end
		if Flight >= 1 then
			FlightConnection:Disconnect()
			Landed = true
			if Bobber then
				Bobber.Position = Landing
				local Plop = Bobber:FindFirstChild("Sound" .. math.random(1, 2))
				if Plop then Plop:Play() end
				BurstSplash(Bobber)
			end
		end
	end)

	repeat
		task.wait()
	until (Landed and Answer) or not Current()
	if FlightConnection.Connected then
		FlightConnection:Disconnect()
	end
	if not Current() then
		return
	end

	-- The server said no - off the dock, no dock of their own, or not on the water. It has already
	-- shown the reason as a toast.
	if not Answer.Ok then
		-- A refused AFK cast waits before the next try, so its toast is not repeated every recast.
		if IsAfk then
			NextAfkCast = os.clock() + (tonumber(AfkSettings.RetrySeconds) or 10)
		end
		Abandon()
		return
	end

	-- 5. THE WAIT, measured from the cast so the server's clock and ours agree on when the bite is.
	--
	-- CLICK TARGETS pop up while waiting, as in their game: each one hit knocks TargetSpeedup seconds
	-- off the wait. The server is told and shortens its own bite to match, with the same floor, so the
	-- two stay in step and a sped-up catch is not refused for arriving early.
	local Floor = CastAt + (tonumber(FishingConfig.BiteFloor) or 2)
	local BiteAt = CastAt + (tonumber(Answer.Bite) or 10)

	local TargetTemplate = Charge.Parent and Charge.Parent:FindFirstChild("ClickyTarget")
	local ClickSound = FishingAssets:FindFirstChild("Sounds") and FishingAssets.Sounds:FindFirstChild("ClickTarget")
	local Interval = tonumber(FishingConfig.TargetInterval) or 0.7
	local Lifetime = tonumber(FishingConfig.TargetLifetime) or 4
	local Speedup = tonumber(FishingConfig.TargetSpeedup) or 0.5
	local LastSpawn = 0
	local Live = {}

	local function DropTarget(Target, Seconds)
		Live[Target] = nil
		if Target.Parent then
			Target:TweenSize(UDim2.new(), Enum.EasingDirection.Out, Enum.EasingStyle.Quad, Seconds, true)
			Debris:AddItem(Target, Seconds)
		end
	end

	local function SpawnTarget()
		if not TargetTemplate then
			return
		end
		local Target = TargetTemplate:Clone()
		Target.Name = "ActiveClickyTarget"
		Target.Visible = true
		Target.Position = UDim2.fromScale(0.5 + math.random(-17, 17) / 100, 0.5 + math.random(-15, 15) / 100)
		local Full = TargetTemplate.Size
		-- A fingertip needs a bigger target than a cursor - 10% of a phone's height is about 38 px.
		if InputService.Platform == "Mobile" then
			Full = UDim2.new(Full.X.Scale * TOUCH_TARGET_SCALE, Full.X.Offset * TOUCH_TARGET_SCALE,
				Full.Y.Scale * TOUCH_TARGET_SCALE, Full.Y.Offset * TOUCH_TARGET_SCALE)
		end
		Target.Size = UDim2.new()
		Target.Parent = TargetTemplate.Parent
		Target:TweenSize(Full, Enum.EasingDirection.Out, Enum.EasingStyle.Quad, 0.2, true)
		Live[Target] = true

		local Hit = false
		local function Register()
			if Hit or not Current() or State ~= "Waiting" then
				return
			end
			Hit = true
			BiteAt = math.max(Floor, BiteAt - Speedup)
			if Track("Shake") then Track("Shake"):Play() end
			if ClickSound then ClickSound:Play() end
			pcall(function()
				Remotes.TargetClicked:FireServer()
			end)
			DropTarget(Target, 0.1)
		end
		-- Kept with its spawn time, so a pad press can find the OLDEST one - the next to expire.
		Live[Target] = { At = os.clock(), Hit = Register }

		if Target:IsA("GuiButton") then
			Target.Activated:Connect(Register)
		else
			-- Their target may be an image rather than a button; catch the press either way.
			Target.InputBegan:Connect(function(Input)
				if Input.UserInputType == Enum.UserInputType.MouseButton1
					or Input.UserInputType == Enum.UserInputType.Touch
				then
					Register()
				end
			end)
		end

		task.delay(Lifetime, function()
			if Live[Target] then
				DropTarget(Target, 1)
			end
		end)
	end

	-- A PAD HAS NO POINTER, so R2 presses the oldest target on screen rather than one under a cursor.
	-- No targets at all on an AFK cast - nobody is there to click them, and the server ignores them.
	OnTargetPress = (not IsAfk) and function()
		local Oldest, OldestAt = nil, math.huge
		for _, Entry in pairs(Live) do
			if type(Entry) == "table" and Entry.At < OldestAt then
				Oldest, OldestAt = Entry, Entry.At
			end
		end
		if Oldest then
			Oldest.Hit()
		end
	end

	repeat
		local Now = os.clock()
		if not IsAfk and Now - LastSpawn >= Interval then
			LastSpawn = Now
			SpawnTarget()
		end
		task.wait()
	until os.clock() >= BiteAt or not Current()
	OnTargetPress = nil

	-- Anything still on screen goes the instant the bite lands.
	for Target in pairs(Live) do
		DropTarget(Target, 0.05)
	end

	if not Current() then
		return
	end

	-- 6. THE BITE. The water is opaque, so there is no fish to show - the bobber is dragged under and
	-- the splash keeps going for as long as the fight lasts.
	State = "Reeling"
	if Track("CastIdle") then Track("CastIdle"):Stop() end
	if Track("Reeling") then Track("Reeling"):Play() end
	local BiteSound = Bobber and Bobber:FindFirstChild("Bite")
	if BiteSound then BiteSound:Play() end
	PlayToolSound("Reel")
	SetSplash(Bobber, true)

	Panic.Visible = true
	ReelingUI.Visible = true
	task.spawn(function()
		while ReelingUI.Visible and Current() do
			TweenService:Create(ReelingUI, TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut), { Rotation = 2 }):Play()
			task.wait(0.7)
			TweenService:Create(ReelingUI, TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut), { Rotation = -2 }):Play()
			task.wait(0.7)
		end
	end)

	-- 7. THE REEL. The fish pulls the bar down; clicks push it up. Top wins, bottom loses.
	local Progress = 0.5
	local Pull = tonumber(Answer.Pull) or 0.5
	local Rest = Bobber and Bobber.Position
	local LastClick = 0

	-- THE AUTOMATIC REEL: an AFK fish comes up steadily over ReelSeconds and is never lost.
	local AutoRate = IsAfk and (0.5 / math.max(0.5, tonumber(AfkSettings.ReelSeconds) or 2.5)) or nil

	OnReelClick = (not IsAfk) and function()
		local Now = os.clock()
		if Now - LastClick < (tonumber(FishingConfig.ClickCooldown) or 0.06) then
			return
		end
		LastClick = Now
		Progress += tonumber(FishingConfig.ClickPush) or 0.12
		if Track("Shake") then Track("Shake"):Play() end

		-- A little FOV kick per click, as theirs did.
		local Camera = workspace.CurrentCamera
		if Camera then
			Camera.FieldOfView = 72
			TweenService:Create(Camera, TweenInfo.new(0.2), { FieldOfView = 70 }):Play()
		end
	end

	local Gradient = ReelingUI:FindFirstChildOfClass("UIGradient")
	local Line = ReelingUI:FindFirstChild("Line")

	-- THE COLOURS ARE YOURS, read off the bar as authored in StarterGui rather than hard-coded here.
	--
	-- The bar's gradient is two halves split at 0.5: the winning (bottom) half and the losing (top)
	-- half, each its own gradient. Captured once per bar, before the first repaint, and the split is
	-- then slid to wherever the fight is - so the art keeps its look and only the line between the
	-- halves moves. Hard-coded colours used to repaint it flat every frame and threw the design away.
	local Colours = Gradient and GetBarColours(Gradient)

	local ReelConnection = RunService.RenderStepped:Connect(function(Delta)
		if AutoRate then
			Progress = math.clamp(Progress + Delta * AutoRate, 0, 1)
		else
			Progress = math.clamp(Progress - Delta * Pull, 0, 1)
		end

		Panic.ImageTransparency = math.clamp(0.4 + Progress * 0.6, 0, 1)

		if Gradient and Colours then
			Gradient.Color = PaintBar(Colours, Progress)
		end
		if Line then
			Line.Position = UDim2.fromScale(0.5, 1 - Progress)
		end

		-- The losing end drags the bobber under.
		if Bobber and Rest then
			Bobber.Position = Rest - Vector3.new(0, 3 * (1 - Progress), 0)
		end
	end)

	repeat
		task.wait()
	until Progress <= 0 or Progress >= 1 or not Current()

	ReelConnection:Disconnect()
	OnReelClick = nil
	if not Current() then
		return
	end

	local Won = Progress >= 1
	SetSplash(Bobber, false)
	StopToolSound("Reel")
	Panic.Visible = false
	ReelingUI.Visible = false
	if Track("Reeling") then Track("Reeling"):Stop() end

	-- 8. THE RESULT. The server pays and shows the loot banner itself; a loss is just a toast. Asked for
	-- in the background so the bobber can start reeling in, and kept so a fish can fly out once the
	-- server confirms what it was.
	local Result
	task.spawn(function()
		local Ok, Answer = pcall(function()
			return Remotes.Reel:InvokeServer(Won)
		end)
		Result = (Ok and type(Answer) == "table") and Answer or { Ok = false }
	end)

	-- Where the line comes out of the water - the fish flies from here.
	local SurfacePoint = Rest

	if Won then
		if Track("Catch") then Track("Catch"):Play() end
	else
		pcall(function()
			ToastsService:SpawnNotification(FishingConfig.Text.GotAway, 2)
		end)
	end

	-- The bobber flicks back to the rod and is gone.
	if Bobber then
		local Home = Root.Position + Root.CFrame.LookVector * 5 + Root.CFrame.UpVector * 4
		TweenService:Create(Bobber, TweenInfo.new(0.1, Enum.EasingStyle.Quad), { Position = Bobber.Position - Vector3.new(0, 2, 0) }):Play()
		task.wait(0.1)
		if Bobber and Current() then
			TweenService:Create(Bobber, TweenInfo.new(0.2, Enum.EasingStyle.Linear), { Position = Home }):Play()
			task.wait(0.2)
		end
	end

	if not Current() then
		return
	end
	Cleanup()

	-- THE CATCH LANDS ON THE DOCK, once the server has said what it was. Only fish - loot has no model
	-- and just gets the banner. Waited for on its own thread so a slow answer cannot hold up the next
	-- cast.
	if Won and SurfacePoint then
		task.spawn(function()
			local Deadline = os.clock() + 5
			while not Result and os.clock() < Deadline do
				task.wait()
			end
			local Reward = Result and Result.Ok and Result.Reward
			if Reward and Reward.Type == "Item" and Reward.Name then
				local BaseName = SplitFishItem(Reward.Name)
				if FishingConfig.GetFish(BaseName) then
					FlyFishOut(Reward.Name, SurfacePoint)
				end
			end
		end)
	end

	task.wait(0.5)
	if Current() then
		if IsAfk then
			NextAfkCast = os.clock() + (tonumber(AfkSettings.RecastSeconds) or 1.5)
		end
		AfkCast = false
		State = "Idle"
	end
end

-- ---------------------------------------------------------------------------------------------
-- Holding the rod
-- ---------------------------------------------------------------------------------------------

local function OnEquipped(NewTool)
	Tool = NewTool
	State = "Idle"

	local Character = LocalPlayer.Character
	local Humanoid = Character and Character:FindFirstChildOfClass("Humanoid")
	local Animator = Humanoid and Humanoid:FindFirstChildOfClass("Animator")

	-- NO GRIP WORK HERE. The rod is a model, not a Roblox Tool, and the server attaches it with a
	-- Motor6D already (ToolAttachUtils, MotorGrip) - which is what lets these animations move it, and
	-- what keeps it out of the hotbar.

	Tracks = {}
	local Folder = FishingAssets.Animations:FindFirstChild("Rod")
	if Animator and Folder then
		for _, Animation in ipairs(Folder:GetChildren()) do
			if Animation:IsA("Animation") then
				local Ok, T = pcall(function()
					return Animator:LoadAnimation(Animation)
				end)
				if Ok and T then
					Tracks[Animation.Name] = T
				end
			end
		end
	end
	if Tracks.Idle then
		Tracks.Idle.Looped = true
		Tracks.Idle:Play()
	end
end

local function OnUnequipped()
	PressInput = nil
	PendingTouch = nil
	OnTargetPress = nil
	-- Stopped before Tool is cleared, since the sound lives on the rod.
	StopToolSound("Reel")
	Abandon()
	StopAllTracks()
	Tracks = {}
	Tool = nil
	State = nil
end

-- The held rod: a MODEL named for the tool and marked ResourceTool by the equip, like the axe.
local function IsRod(Child)
	return Child.Name == FishingConfig.ToolName and Child:GetAttribute("ResourceTool") ~= nil
end

local function WatchCharacter(Character)
	Character.ChildAdded:Connect(function(Child)
		-- The attribute is set before parenting on the server, but replication order is not guaranteed,
		-- so a name match is accepted a moment later if the attribute trails it.
		if Child.Name == FishingConfig.ToolName then
			if not IsRod(Child) then
				task.wait()
			end
			if Child.Parent == Character and Tool ~= Child then
				OnEquipped(Child)
			end
		end
	end)
	Character.ChildRemoved:Connect(function(Child)
		if Child == Tool then
			OnUnequipped()
		end
	end)

	local Existing = Character:FindFirstChild(FishingConfig.ToolName)
	if Existing then
		OnEquipped(Existing)
	end
end

-- WHICH KIND OF PRESS this is, or nil. R2 matches InputService, which is what chopping, placement and
-- the boats all use - one action button across the game.
local function PressKind(Input)
	if Input.UserInputType == Enum.UserInputType.MouseButton1 then
		return "Mouse"
	elseif Input.UserInputType == Enum.UserInputType.Touch then
		return "Touch"
	elseif Input.KeyCode == Enum.KeyCode.ButtonR2 then
		return "Pad"
	end
	return nil
end

-- Whether Input is the SAME press as Held. A touch is its own InputObject, so identity is exact; a
-- button or mouse press is matched by what it is, which is all a second one could be anyway.
local function SamePress(Held, Input)
	if not Held then
		return false
	end
	if Held.UserInputType == Enum.UserInputType.Touch then
		return Held == Input
	end
	return PressKind(Held) ~= nil and PressKind(Held) == PressKind(Input)
end

-- Starts a cast held by Input. Cast() runs synchronously up to its first wait, so Released is already
-- reset when this returns - which is what lets a quick tap release straight after.
local function BeginCast(Input)
	PressInput = Input
	task.spawn(Cast)
end

-- ---------------------------------------------------------------------------------------------
-- The hint line
-- ---------------------------------------------------------------------------------------------

local HINT_NAME = "FishingHint"
local HintKey = nil

-- RETIRED AFTER THIS MANY CATCHES, ever (v3.9.243, Marc: "maybe have it not be there after 5 catches").
-- 0 keeps it on for good.
local HINT_RETIRE_AFTER = 5

-- Lifetime catches, read from the replicated AchievementData.FishCaught rather than counted here, so it
-- survives rejoins. Progress is PER STAGE - claiming a stage subtracts what it needed and bumps Stage -
-- so a Stage above 1 means at least stage 1's 25 fish were caught, which is past any sensible limit.
-- The manager saves in 2s batches, so the hint goes a moment after the fifth catch, not on it.
-- Re-read at most twice a second: this is asked every frame while the rod is out, and the replicated
-- read may copy the whole achievements table. Once retired it stays retired for the session.
local RetiredCache, RetiredCheckedAt = false, 0

local function HintRetired()
	if HINT_RETIRE_AFTER <= 0 then
		return false
	end
	if RetiredCache or os.clock() - RetiredCheckedAt < 0.5 then
		return RetiredCache
	end
	RetiredCheckedAt = os.clock()

	local Ok, Data = pcall(PlayerDataClient.Get, "AchievementData")
	local Entry = Ok and type(Data) == "table" and Data.FishCaught
	if type(Entry) == "table" then
		RetiredCache = (tonumber(Entry.Stage) or 1) > 1 or (tonumber(Entry.Progress) or 0) >= HINT_RETIRE_AFTER
	end
	return RetiredCache
end

-- The loot banner ("You caught...") sits at the same height - the hint steps out of its way while it
-- is up rather than moving somewhere it would collide with the charge or reel bars.
--
-- READ OFF THE FADE AS WELL AS Visible. RewardsController fades Banner.Content's GroupTransparency in
-- and out, and that is the signal that measurably tracks the banner being on screen; Visible alone
-- read false throughout a banner in testing.
local function LootBannerUp()
	local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local GameUI = Gui and Gui:FindFirstChild("GameUI")
	local Banner = GameUI and GameUI:FindFirstChild("LootBanner")
	if not Banner then
		return false
	end
	local Content = Banner:FindFirstChild("Content")
	return Banner.Visible or (Content ~= nil and Content:IsA("CanvasGroup") and Content.GroupTransparency < 0.95)
end

local HintText = {
	-- Status rather than instruction, so unlike the others it does not retire after five catches.
	Afk = { PC = "AFK fishing - sit back and relax!" },
	Idle = { PC = "Hold click to cast", Mobile = "Hold the screen to cast", Console = "Hold R2 to cast" },
	Charging = { PC = "Let go to cast!", Mobile = "Let go to cast!", Console = "Let go of R2 to cast!" },
	Waiting = { PC = "Click the targets to hurry the bite", Mobile = "Tap the targets to hurry the bite", Console = "Press R2 to hit the targets" },
	Reeling = { PC = "Click fast to reel it in!", Mobile = "Tap fast to reel it in!", Console = "Press R2 fast to reel it in!" },
}

-- Built in code and rebuilt if a respawn reset the gui. Styled off the Luck label so it matches the
-- authored fishing UI.
--
-- UNDER GameUI AT ZIndex 0, NOT UNDER FishingUI (v3.9.243). FishingUI is DisplayOrder 5 against GameUI's
-- 0, so a hint there drew over EVERY menu - it sat on the Starter Pack's buy button in testing. As the
-- lowest child of GameUI, any menu or banner opened on top of the dock covers it instead.
local function GetHint()
	local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local Main = Gui and Gui:FindFirstChild("FishingUI")
	local Host = Gui and Gui:FindFirstChild("GameUI") or Main
	if not Host then
		return nil
	end
	local Hint = Host:FindFirstChild(HINT_NAME)
	if Hint then
		return Hint
	end

	Hint = Instance.new("TextLabel")
	Hint.Name = HINT_NAME
	Hint.AnchorPoint = Vector2.new(0.5, 1)
	Hint.Position = UDim2.fromScale(0.5, 0.8)
	Hint.Size = UDim2.fromScale(0.5, 0.045)
	Hint.BackgroundTransparency = 1
	Hint.TextScaled = true
	Hint.TextColor3 = Color3.new(1, 1, 1)
	Hint.Text = ""
	Hint.Visible = false
	Hint.Active = false
	Hint.ZIndex = 0
	local Luck = Main and Main:FindFirstChild("Luck", true)
	if Luck and Luck:IsA("TextLabel") then
		Hint.FontFace = Luck.FontFace
	else
		Hint.Font = Enum.Font.FredokaOne
	end
	local Stroke = Instance.new("UIStroke")
	Stroke.Thickness = 2.5
	Stroke.Color = Color3.new(0, 0, 0)
	Stroke.Parent = Hint
	Hint.Parent = Host
	return Hint
end

-- Cheap per frame: it only touches the label when the state or the platform actually changed.
local function UpdateHint()
	local Platform = InputService.Platform or "PC"
	-- Only asked while the rod is out, so nothing is read every frame for players who are not fishing.
	local ShowAfk = State ~= nil and (AfkCast or (OnAfkPad and State == "Idle"))
	local Hidden = State ~= nil and (LootBannerUp() or (not ShowAfk and HintRetired()))
	local Key = tostring(State) .. "|" .. Platform .. "|" .. tostring(Hidden) .. "|" .. tostring(ShowAfk)
	if Key == HintKey then
		return
	end
	local Hint = GetHint()
	if not Hint then
		return
	end
	HintKey = Key

	local Texts = State and not Hidden and HintText[ShowAfk and "Afk" or State]
	local Text = Texts and (Texts[Platform] or Texts.PC)
	-- A string or nothing: when Hidden, Texts is FALSE rather than nil, and "~= nil" left an empty label
	-- switched on.
	local Show = type(Text) == "string"
	Hint.Visible = Show
	Hint.Text = Show and Text or ""
end

function FishingController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if FishingConfig.Enabled == false then
		return
	end

	FishingAssets = ReplicatedStorage:WaitForChild("Assets"):WaitForChild("GAME"):WaitForChild("Fishing")
	local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Fishing")
	Remotes = {
		Cast = Folder:WaitForChild("Cast"),
		Reel = Folder:WaitForChild("Reel"),
		TargetClicked = Folder:WaitForChild("TargetClicked"),
	}

	-- PRESS: start charging, pull on the line while reeling, or (pad) hit a target while waiting.
	-- RELEASE: cast - but only by the press that started the charge.
	UserInputService.InputBegan:Connect(function(Input, Processed)
		local Kind = PressKind(Input)
		if Processed or not Kind or not State then
			return
		end

		if State == "Reeling" and OnReelClick then
			OnReelClick()
		elseif State == "Waiting" and Kind == "Pad" and OnTargetPress then
			OnTargetPress()
		elseif State == "Idle" then
			if Kind == "Touch" then
				-- NOT YET: a touch could be the start of a camera swipe. It becomes a charge only if it is
				-- still down and still in place a moment later.
				local Pending = { Input = Input, From = Input.Position }
				PendingTouch = Pending
				task.delay(TOUCH_HOLD_SECONDS, function()
					if PendingTouch == Pending and State == "Idle" then
						PendingTouch = nil
						BeginCast(Input)
					end
				end)
			else
				BeginCast(Input)
			end
		end
	end)

	-- A pending touch that travels is a camera drag - it is dropped and never casts.
	UserInputService.InputChanged:Connect(function(Input)
		local Pending = PendingTouch
		if Pending and Pending.Input == Input
			and (Input.Position - Pending.From).Magnitude > TOUCH_DRAG_PIXELS then
			PendingTouch = nil
		end
	end)

	UserInputService.InputEnded:Connect(function(Input)
		-- A QUICK TAP - lifted before it became a hold, without moving. Casts at once, like a click.
		local Pending = PendingTouch
		if Pending and Pending.Input == Input then
			PendingTouch = nil
			if State == "Idle" then
				BeginCast(Input)
				Released = true
				PressInput = nil
			end
			return
		end

		if State == "Charging" and SamePress(PressInput, Input) then
			Released = true
			PressInput = nil
		end
	end)

	RunService.Heartbeat:Connect(UpdateHint)

	-- THE AFK PAD. Checked a few times a second while the rod is out: standing on a pad with the rod idle
	-- starts an automatic cast. A press of the player's own (charging, or a touch still deciding) wins.
	local AfkAccumulator = 0
	-- -math.huge, not 0: os.clock() starts near 0 in a fresh client, so a 0 here would swallow the toast
	-- for the first ToastCooldown seconds - exactly when a rejoin puts an AFK player back on the pad.
	local LastAfkToast = -math.huge
	RunService.Heartbeat:Connect(function(Delta)
		AfkAccumulator += Delta
		if AfkAccumulator < 0.25 then
			return
		end
		AfkAccumulator = 0

		local Character = LocalPlayer.Character
		local Root = Character and Character:FindFirstChild("HumanoidRootPart")
		local Zone = State ~= nil and Root and FishingConfig.GetAfkZoneAt(Root.Position) or nil
		local WasOnPad = OnAfkPad
		OnAfkPad = Zone ~= nil

		-- STEPPING ONTO THE PAD says what AFK fishing costs (v3.9.292, Marc: "tell the player in toast
		-- where you are standing on the pad"). On the step, not every check, and not again within
		-- ToastCooldown - walking along the pad's edge flickers in and out of it.
		if OnAfkPad and not WasOnPad then
			local AfkSettings = FishingConfig.Afk or {}
			local Text = AfkSettings.ToastText
			local Now = os.clock()
			if type(Text) == "string" and Text ~= "" and Now - LastAfkToast >= (tonumber(AfkSettings.ToastCooldown) or 30) then
				LastAfkToast = Now
				pcall(function()
					ToastsService:SpawnNotification(Text, tonumber(AfkSettings.ToastSeconds) or 4)
				end)
			end
		end

		if Zone and State == "Idle" and Tool and not PressInput and not PendingTouch
			and os.clock() >= NextAfkCast
		then
			task.spawn(Cast, Zone)
		end
	end)

	if LocalPlayer.Character then
		WatchCharacter(LocalPlayer.Character)
	end
	LocalPlayer.CharacterAdded:Connect(function(Character)
		OnUnequipped()
		WatchCharacter(Character)
	end)
end

return FishingController
