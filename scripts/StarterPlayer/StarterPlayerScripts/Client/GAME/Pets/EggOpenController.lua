-- EggOpenController.luau
-- Egg displays and the hatch animation (v3.9.317, rebuilt v3.9.331).
--
-- THE ANIMATION IS PORTED from the team's other game (StarterGui.EggOpen there), kept to its timing and
-- look: the eggs float in front of the camera and shake five times with rays, sparkles and a rising shake
-- sound, flash white and pop, then each pet spins in with a name tag and a rarity badge - Legendary and up
-- with fireworks and their own sound. Its effects were copied into Assets.GAME.EggOpenFX.
--
-- WHAT CHANGED IN THE PORT: this game's eggs and pets are multi-part Models, so they are scaled with
-- ScaleTo and moved with PivotTo (the original sized a single MeshPart); rarity colours come from
-- ItemCatalog.RarityGradients; menus close through MenuController; fireworks are FireworkEffect. A pet that
-- has an Animations.Pet plays it while it is shown.
--
-- The ROLL is the server's (EggService). This only asks to buy and plays back what it was given.
--
-- API:
--   EggOpenController.Start()
--   EggOpenController.Play(EggId, PetIds)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local ContextActionService = game:GetService("ContextActionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CONFIG = Shared:WaitForChild("CONFIG")
local EggConfig = require(CONFIG:WaitForChild("Content"):WaitForChild("EggConfig"))
local ItemCatalog = require(CONFIG:WaitForChild("Content"):WaitForChild("ItemCatalog"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local ClientRoot = script:FindFirstAncestor("Client")
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local FireworkEffect = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Effects"):WaitForChild("FireworkEffect"))
local PurchaseController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("Commerce"):WaitForChild("PurchaseController"))
local MarketInfo = require(CONFIG:WaitForChild("Commerce"):WaitForChild("MarketInfo"))
local BiomeConfig = require(CONFIG:WaitForChild("World"):WaitForChild("BiomeConfig"))
local PlayerDataClient = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("PlayerDataClient"))
local KeybindIconManager = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("KeybindIconManager"))
local PlatformUiConfig = require(CONFIG:WaitForChild("Core"):WaitForChild("PlatformUiConfig"))
local CreativeModeConfig = require(CONFIG:WaitForChild("Data"):WaitForChild("CreativeModeConfig"))
-- Defined with the biome locks, further down; declared here so everything above can see them.
local Locks, IsEggBiomeOpen, RefreshLocks

local RobuxGlyph = "\u{E002}"

local EggOpenController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local Playing = false

local FX = nil -- Assets.GAME.EggOpenFX
local Screen = nil -- the ScreenGui the name tags draw on

local function GameAssets()
	return ReplicatedStorage:WaitForChild("Assets"):WaitForChild("GAME")
end

-- THE FREE FIRST EGG (v3.9.425): EggConfig.FirstEgg, offered by the server through this attribute.
local FirstEgg = EggConfig.FirstEgg or {}
local function IsFreeEgg(EggId)
	return EggId == FirstEgg.Egg and LocalPlayer:GetAttribute(FirstEgg.Attribute or "FirstEggState") == "Pending"
end

function EggOpenController.IsPlaying()
	return Playing
end

local function Toast(Message)
	pcall(function()
		ToastsService:SpawnNotification(Message, 2.5, Color3.fromRGB(255, 75, 78))
	end)
end

local function PlayFxSound(Name, Speed)
	-- This game's own sound first (EggConfig.Sounds), then the ported EggOpenFX one.
	local Sfx = SoundService:FindFirstChild("SFX")
	local Mapped = EggConfig.Sounds and EggConfig.Sounds[Name]
	local Template = (Mapped and Sfx and Sfx:FindFirstChild(Mapped, true)) or (FX and FX:FindFirstChild(Name))
	if not Template or not Template:IsA("Sound") then
		return
	end
	local Sound = Template:Clone()
	Sound.PlaybackSpeed = Speed or Template.PlaybackSpeed
	Sound.Parent = SoundService
	Sound:Play()
	Sound.Ended:Once(function()
		Sound:Destroy()
	end)
end

-- The original's own projection, kept so the name tags sit exactly under each egg.
local function WorldToScreen(At)
	local Camera = workspace.CurrentCamera
	local Point = Camera.CFrame:PointToObjectSpace(At)
	local Aspect = Camera.ViewportSize.X / Camera.ViewportSize.Y
	local HFactor = math.tan(math.rad(Camera.FieldOfView) / 2)
	local WFactor = Aspect * HFactor
	local X = (Point.X / Point.Z) / -WFactor
	local Y = (Point.Y / Point.Z) / HFactor
	return Vector2.new(Camera.ViewportSize.X * (0.5 + 0.5 * X), Camera.ViewportSize.Y * (0.5 + 0.5 * Y))
end

-- A model scaled so its biggest side is Target studs - this game's eggs and pets are all different sizes.
local function FitScale(Model, Target)
	local _, Size = Model:GetBoundingBox()
	local Biggest = math.max(Size.X, Size.Y, Size.Z)
	if Biggest > 0 then
		Model:ScaleTo(Model:GetScale() * (Target / Biggest))
	end
end

local function SetModelTransparency(Model, Alpha)
	for _, Part in ipairs(Model:GetDescendants()) do
		if Part:IsA("BasePart") then
			Part.Transparency = math.max(Part:GetAttribute("_BaseT") or 0, Alpha)
		elseif Part:IsA("Decal") or Part:IsA("Texture") then
			Part.Transparency = Alpha
		end
	end
end

local function Prepare(Model)
	for _, Part in ipairs(Model:GetDescendants()) do
		if Part:IsA("BasePart") then
			Part.Anchored = true
			Part.CanCollide = false
			Part.CanQuery = false
			Part.CanTouch = false
			Part.CastShadow = false
			Part:SetAttribute("_BaseT", Part.Transparency)
		elseif Part:IsA("Script") or Part:IsA("LocalScript") or Part:IsA("ModuleScript") then
			Part:Destroy()
		end
	end
	if not Model.PrimaryPart then
		Model.PrimaryPart = Model:FindFirstChild("HumanoidRootPart") or Model:FindFirstChildWhichIsA("BasePart", true)
	end
end

local function EmitterOn(Holder, Name)
	local Template = FX and FX:FindFirstChild(Name)
	if not Template then
		return nil
	end
	local Emitter = Template:Clone()
	Emitter.Enabled = false
	Emitter.Parent = Holder
	return Emitter
end

-- The pet's own "Pet" animation while it is shown, if it has one. Rigged pets move only their jointed parts,
-- so the root stays anchored and the pose plays on top.
local function PlayPetAnimation(Pet)
	local Folder = Pet:FindFirstChild("Animations")
	local Animation = Folder and Folder:FindFirstChild("Pet")
	local Controller = Pet:FindFirstChildWhichIsA("AnimationController", true) or Pet:FindFirstChildWhichIsA("Humanoid", true)
	if not (Animation and Animation:IsA("Animation") and Controller) then
		return
	end
	local Animator = Controller:FindFirstChildOfClass("Animator") or Instance.new("Animator")
	Animator.Parent = Controller
	local Root = Pet:FindFirstChild("HumanoidRootPart")
	for _, Part in ipairs(Pet:GetDescendants()) do
		-- Only the root stays anchored, so the Motor6Ds can pose the limbs.
		if Part:IsA("BasePart") and Part ~= (Root or Pet.PrimaryPart) then
			Part.Anchored = false
		end
	end
	local Ok, Track = pcall(function()
		return Animator:LoadAnimation(Animation)
	end)
	if Ok and Track then
		Track.Looped = true
		Track:Play(0.1)
	end
end

-- Hide the HUD for the scene and put it back exactly as it was.
local function SetHudHidden(Hidden, Saved)
	local PlayerGui = LocalPlayer:FindFirstChild("PlayerGui")
	if not PlayerGui then
		return Saved
	end
	if Hidden then
		Saved = {}
		for _, Name in ipairs({ "GameUI", "RivetUI" }) do
			local Gui = PlayerGui:FindFirstChild(Name)
			if Gui and Gui:IsA("ScreenGui") then
				Saved[Gui] = Gui.Enabled
				Gui.Enabled = false
			end
		end
		return Saved
	end
	for Gui, Was in pairs(Saved or {}) do
		if Gui.Parent then
			Gui.Enabled = Was
		end
	end
	return nil
end

function EggOpenController.Play(EggId, PetIds)
	if Playing then
		return
	end
	local Egg = EggConfig.Eggs[EggId]
	local EggFolder = GameAssets():FindFirstChild(EggConfig.EggFolder)
	local EggTemplate = Egg and EggFolder and EggFolder:FindFirstChild(Egg.Model)
	if not EggTemplate or not FX or type(PetIds) ~= "table" or #PetIds == 0 then
		return
	end
	Playing = true

	local Camera = workspace.CurrentCamera
	if MenuController.CurrentUI then
		pcall(MenuController.CloseUI, MenuController.CurrentUI)
	end
	local SavedHud = SetHudHidden(true)

	local Folder = Instance.new("Model")
	Folder.Name = "EggOpen"
	Folder.Parent = Camera
	local HL = FX:FindFirstChild("Highlight"):Clone()
	HL.OutlineColor = Color3.new(0, 0, 0)
	HL.FillTransparency = 1
	HL.FillColor = Color3.new(1, 1, 1)
	HL.Parent = Folder

	-- LAYOUT, as the original: up to 3 rows, big eggs for 3 or fewer.
	local Amount = #PetIds
	local Rows = math.min(math.floor(Amount / 5) + 1, 3)
	local IsBig = Amount <= 3
	local PerRow = math.ceil(Amount / Rows)
	local Remaining = Amount
	local Eggs = {}
	for Row = 1, Rows do
		local Doing = math.min(Remaining, PerRow)
		for Index = 1, Doing do
			local PetId = PetIds[(Row - 1) * PerRow + Index]
			if PetId then
				local Model = EggTemplate:Clone()
				Prepare(Model)
				-- UPRIGHT (v3.9.333). The egg model's pivot is rotated (its "up" points sideways), so posing the
				-- pivot straight showed the egg's underside. The template stands upright in the world, so the pivot
				-- is measured against a world-aligned frame at the same spot and that offset is kept every frame.
				local Pivot = Model:GetPivot()
				local Upright = CFrame.new(Pivot.Position):ToObjectSpace(Pivot)
				Model.Parent = Folder
				-- SIZE (v3.9.338): a bit bigger on screen than the original (0.49 / 0.35), spacing grown to match so
				-- a three-egg hatch does not overlap.
				local EggSize = IsBig and 0.56 or 0.40
				FitScale(Model, EggSize)
				local Pos = Vector3.new(Index - (Doing + 1) / 2, Row - (Rows + 1) / 2, 0)
				local Base = CFrame.new(Pos.X * EggSize * 1.12, Pos.Y * EggSize * 1.25, IsBig and -1.35 or -1.8)
				local Holder = Instance.new("Attachment")
				Holder.Parent = Model.PrimaryPart
				local Value = Instance.new("CFrameValue")
				Value.Value = Base
				table.insert(Eggs, {
					Model = Model,
					Upright = Upright,
					Base = Base,
					CF = Value,
					Pet = PetId,
					Scale = Model:GetScale(),
					Holder = Holder,
					Rays = EmitterOn(Holder, "Rays"),
					Sparkles = EmitterOn(Holder, "Sparkles"),
				})
			end
		end
		Remaining -= Doing
	end

	-- PARTICLES (v3.9.338): the holder sits on the egg's mesh, whose axes are turned sideways, so the ray fan
	-- came out edge-on. It is turned to face the camera every frame, so the burst lies flat on the screen.
	local CameraFacing = function(Holder)
		if Holder and Holder.Parent and Holder.Parent:IsA("BasePart") then
			Holder.WorldCFrame = CFrame.new(Holder.Parent.Position) * Camera.CFrame.Rotation
		end
	end
	RunService:BindToRenderStep("EggOpen", Enum.RenderPriority.Last.Value, function()
		local T = os.clock()
		for _, E in ipairs(Eggs) do
			if E.Model.Parent then
				local CF = E.CF.Value
				CF *= CFrame.new(0, math.sin(T * 2) * 0.02, 0) * CFrame.Angles(-math.rad(math.sin(T * 2) * 3), math.rad(math.sin(T) * 5), 0)
				E.Model:PivotTo((Camera.CFrame * CFrame.new(CF.Position)) * (CF - CF.Position) * E.Upright)
				CameraFacing(E.Holder)
			end
		end
	end)

	-- FIVE SHAKES, each harder, rays and sparkles bursting, the camera punching in; white flash on the last.
	task.wait(0.25)
	local Interval = 0.9
	for I = 1, 5 do
		PlayFxSound("Shake", 1.3 + (I - 1) / 17)
		for _, E in ipairs(Eggs) do
			E.Base = E.Base + Vector3.new(0, 0, 0.04)
			if E.Rays then E.Rays:Emit(10) end
			if E.Sparkles then E.Sparkles:Emit(7) end
			local Out = E.Base * CFrame.new(math.random(-25, 25) / 600, math.random(-25, 25) / 600, 0.3)
				* CFrame.Angles(math.rad(math.random(-310, 310) / 10), math.rad(math.random(-370, 370) / 10), math.rad(math.random(-200, 200) / 10))
			TweenService:Create(E.CF, TweenInfo.new(Interval * 0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Value = Out }):Play()
			local Back = E.Base
			task.delay(Interval * 0.15, function()
				TweenService:Create(E.CF, TweenInfo.new(Interval * 0.7, Enum.EasingStyle.Elastic, Enum.EasingDirection.Out), { Value = Back }):Play()
			end)
		end
		TweenService:Create(Camera, TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut), { FieldOfView = Camera.FieldOfView - 3 }):Play()
		if I == 5 then
			task.delay(0.1, function()
				TweenService:Create(HL, TweenInfo.new(0.4), { FillTransparency = 0, OutlineColor = Color3.new(1, 1, 1) }):Play()
			end)
		end
		task.wait(Interval * 0.38)
	end

	-- POP: the eggs shrink to nothing and fade as the camera punches in harder.
	for _, E in ipairs(Eggs) do
		local Shrink = Instance.new("NumberValue")
		Shrink.Value = 1
		Shrink.Changed:Connect(function(V)
			if E.Model.Parent then
				E.Model:ScaleTo(math.max(0.001, E.Scale * V))
				SetModelTransparency(E.Model, 1 - V)
			end
		end)
		TweenService:Create(Shrink, TweenInfo.new(0.2), { Value = 0.01 }):Play()
	end
	TweenService:Create(Camera, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut), { FieldOfView = Camera.FieldOfView - 10 }):Play()
	task.wait(0.2)

	task.delay(0.05, function()
		TweenService:Create(HL, TweenInfo.new(0.3), { FillTransparency = 1, OutlineColor = Color3.new(0, 0, 0) }):Play()
	end)
	PlayFxSound("Open")
	TweenService:Create(Camera, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut), { FieldOfView = 70 }):Play()
	-- FIREWORKS ON EVERY HATCH (v3.9.339): a volley launched well behind the pets (they sit ~1.5 studs from
	-- the camera, the rockets ~22-28), rising from below the screen and bursting in view behind them.
	local function ScreenFireworks(Count)
		local From = Camera.CFrame
		task.spawn(function()
			for _ = 1, Count do
				local Origin = (From * CFrame.new(math.random(-12, 12), -10, -(22 + math.random(0, 6)))).Position
				pcall(FireworkEffect.Play, Origin, { LaunchStuds = 9 + math.random(0, 4) })
				task.wait(math.random(15, 35) / 100)
			end
		end)
	end
	ScreenFireworks(5)

	-- REVEAL: each pet spins round to face you, with its name and a rarity badge that pops in after.
	local PetsShown = {}
	local Tags = {}
	local RevealSoundPlayed = false
	local AnyBig = false
	for _, E in ipairs(Eggs) do
		local Info = EggConfig.Pets[E.Pet]
		if Info and EggConfig.BigRarities[Info.Rarity or "Common"] then
			AnyBig = true
		end
	end
	for _, E in ipairs(Eggs) do
		local Info = EggConfig.Pets[E.Pet]
		local Template = Info and EggConfig.FindPetModel(GameAssets(), E.Pet)
		if Template then
			local Pet = Template:Clone()
			Prepare(Pet)
			Pet.Parent = Folder
			FitScale(Pet, IsBig and 0.52 or 0.37) -- v3.9.338: a bit bigger (was 0.45 / 0.32)
			PlayPetAnimation(Pet)
			local Spot = E.Base.Position
			local Value = Instance.new("CFrameValue")
			Value.Value = CFrame.new(Spot) * CFrame.Angles(0, math.rad(1), 0)
			TweenService:Create(Value, TweenInfo.new(0.2), { Value = CFrame.new(Spot) * CFrame.Angles(0, math.pi, 0) }):Play()

			local Holder = Instance.new("Attachment")
			Holder.Parent = Pet.PrimaryPart
			local Wave = EmitterOn(Holder, "Wave")
			if Wave then Wave:Emit(1) end
			local Sparkles = EmitterOn(Holder, "Sparkles2")
			if Sparkles then Sparkles:Emit(10) end

			table.insert(PetsShown, { Model = Pet, CF = Value, Holder = Holder })
			CameraFacing(Holder)

			local At = WorldToScreen((Camera.CFrame * CFrame.new(Spot)).Position)
			local Tag = FX.Nametag:Clone()
			Tag.Position = UDim2.fromOffset(At.X, At.Y) + UDim2.fromScale(0, 0.02)
			Tag.Text = Info.DisplayName
			Tag.Visible = true
			local Rarity = Info.Rarity or "Common"
			local Style = ItemCatalog.RarityGradients and ItemCatalog.RarityGradients[Rarity]
			if Style then
				Tag.Rarity.UIGradient.Color = Style.Gradient
				Tag.Rarity.UIStroke.Color = Style.Color
			end
			Tag.Rarity.Text = Rarity
			Tag.Rarity.Size = UDim2.new()
			-- ITS PERK UNDER THE RARITY (v3.9.506) [Marc: the pet tutorial had "a lot of friction"]: what the pet
			-- does, said as it hatches, which replaced the pet guide's perk step. A copy of the Rarity label, white
			-- rather than the rarity's colours, with the perk's name ("Extra Materials", not the whole sentence).
			local PerkName = type(Info.Perk) == "string" and (Info.Perk:match("^(.-):") or Info.Perk) or ""
			if PerkName ~= "" then
				local PerkLabel = Tag.Rarity:Clone()
				PerkLabel.Name = "Perk"
				local Gradient = PerkLabel:FindFirstChildOfClass("UIGradient")
				if Gradient then
					Gradient:Destroy()
				end
				PerkLabel.TextColor3 = Color3.new(1, 1, 1)
				PerkLabel.Text = PerkName
				PerkLabel.Position = UDim2.fromScale(0.5, 1.75)
				PerkLabel.Parent = Tag
			end
			Tag.Parent = Screen
			table.insert(Tags, Tag)

			task.delay(0.5, function()
				-- ONE REVEAL SOUND PER HATCH (v3.9.341): every pet reveals at the same moment, so a Buy 3 used to
				-- stack three copies. The first pet plays it for all: Legendary (plus the big firework volley) if any
				-- pet in the batch is Legendary or above, otherwise the normal reveal.
				if not RevealSoundPlayed then
					RevealSoundPlayed = true
					if AnyBig then
						PlayFxSound("Legendary")
						ScreenFireworks(8)
					else
						PlayFxSound("Reveal")
					end
				end
				if Tag.Parent then
					Tag.Rarity:TweenSize(UDim2.fromScale(0.75, 0.7), Enum.EasingDirection.Out, Enum.EasingStyle.Quad, 0.2, true)
					local PerkLabel = Tag:FindFirstChild("Perk")
					if PerkLabel then
						PerkLabel:TweenSize(UDim2.fromScale(1.6, 0.55), Enum.EasingDirection.Out, Enum.EasingStyle.Quad, 0.2, true)
					end
					pcall(MenuController.Sparkles, Tag.Rarity)
				end
			end)
		end
	end

	RunService:BindToRenderStep("PetMove", Enum.RenderPriority.Last.Value, function()
		local T = os.clock()
		for _, P in ipairs(PetsShown) do
			if P.Model.Parent then
				local CF = P.CF.Value * CFrame.Angles(-math.rad(math.sin(T * 2) * 3), math.rad(math.sin(T) * 5), 0)
				P.Model:PivotTo((Camera.CFrame * CFrame.new(CF.Position)) * (CF - CF.Position))
				CameraFacing(P.Holder)
			end
		end
	end)

	task.wait(2)

	-- DROP OUT (v3.9.339): rather than vanishing, each pet hops and falls off the bottom of the screen in
	-- quick turn, its name tag sliding down with it.
	local DropTime = 0.45
	for Index, P in ipairs(PetsShown) do
		task.delay((Index - 1) * 0.06, function()
			TweenService:Create(P.CF, TweenInfo.new(DropTime, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Value = P.CF.Value - Vector3.new(0, 2, 0) }):Play()
			local Tag = Tags[Index]
			if Tag and Tag.Parent then
				Tag:TweenPosition(Tag.Position + UDim2.fromScale(0, 0.8), Enum.EasingDirection.In, Enum.EasingStyle.Back, DropTime, true)
			end
		end)
	end
	task.wait(DropTime + (#PetsShown - 1) * 0.06 + 0.05)

	RunService:UnbindFromRenderStep("PetMove")
	RunService:UnbindFromRenderStep("EggOpen")
	Folder:Destroy()
	for _, Tag in ipairs(Tags) do
		Tag:Destroy()
	end
	Camera.FieldOfView = 70
	SetHudHidden(false, SavedHud)
	Playing = false
end

local FailMessages = {
	CannotAfford = "Not enough Gems",
	Locked = "Unlock this egg's biome first!",
	Busy = "Hold on a second",
}

local function TryOpen(EggId, Amount)
	if Playing then
		return
	end
	local Remote = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Pets"):WaitForChild("BuyEgg")
	local Ok, Result = pcall(Remote.InvokeServer, Remote, EggId, Amount or 1)
	if not Ok or type(Result) ~= "table" then
		Toast("Could not open that egg")
		return
	end
	if not Result.Ok then
		local Message = FailMessages[Result.Error] or "Could not open that egg"
		if Result.Error == "Locked" and Result.Biome then
			Message = "Reach " .. Result.Biome .. " to open this egg!"
		end
		Toast(Message)
		return
	end
	task.spawn(EggOpenController.Play, Result.Egg, Result.Pets)
end

-- ---------------------------------------------------------------------------------------------
-- THE BUY MENU (v3.9.335): GameUI.EggBuyMenu, built from the Offline Earnings menu. The question, the egg
-- spinning in a viewport, one Gem button per EggConfig.BuyAmounts (Price x Amount) and a Robux button for
-- one egg (the egg's RobuxProduct; "Coming soon!" until that product is registered in MarketInfo).
-- ---------------------------------------------------------------------------------------------

local Menu = nil
local SpinConnection = nil

local function PlayUiSound(Name)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(Name, true)
	if Template and Template:IsA("Sound") then
		local Sound = Template:Clone()
		Sound.Parent = SoundService
		Sound:Play()
		Sound.Ended:Once(function()
			Sound:Destroy()
		end)
	end
end

-- ---------------------------------------------------------------------------------------------
-- SHORTCUTS (v3.9.432) [Marc: "add the 1x and 3x shortcuts"] - PlatformUiConfig.EggBuyKeys. While the
-- menu is open, One presses the Gem BUY 1 (or the free egg's HATCH) and Three the Gem BUY 3 - the very same
-- handlers the buttons run. Never a Robux button. Bound only while the menu is up, above the prompts and
-- the inventory key and SUNK, so X does not also fire a prompt and Y does not open the inventory; the egg
-- prompts themselves are switched off while it is open, so E cannot reopen it underneath either.
-- ---------------------------------------------------------------------------------------------
local SHORTCUT_ACTION = "EggBuyShortcut"
local Shortcuts = {} -- "One"/"Three" -> the button's click handler, for the menu now open
local OpenedAt = 0

local function SetEggPromptsEnabled(Enabled)
	for _, Lock in pairs(Locks or {}) do
		if Lock.Prompt and Lock.Prompt.Parent then
			Lock.Prompt.Enabled = Enabled
		end
	end
end

local function UnbindShortcuts()
	table.clear(Shortcuts)
	local Info = ContextActionService:GetBoundActionInfo(SHORTCUT_ACTION)
	if Info and next(Info) ~= nil then
		ContextActionService:UnbindAction(SHORTCUT_ACTION)
	end
	SetEggPromptsEnabled(true)
end

local function BindShortcuts()
	local Keys = PlatformUiConfig.EggBuyKeys
	if not Keys or next(Shortcuts) == nil then
		return
	end
	local All = {}
	for Name in pairs(Shortcuts) do
		for _, Key in ipairs(Keys[Name] or {}) do
			table.insert(All, Key)
		end
	end
	if #All == 0 then
		return
	end
	OpenedAt = os.clock()
	SetEggPromptsEnabled(false)
	ContextActionService:BindActionAtPriority(SHORTCUT_ACTION, function(_, State, Input)
		if State ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Sink
		end
		-- The guard: E opened this menu a moment ago - don't let the same tapping buy as well.
		if Playing or not (Menu and Menu.Visible) or os.clock() - OpenedAt < (tonumber(Keys.GuardSeconds) or 0.5) then
			return Enum.ContextActionResult.Sink
		end
		local Handler = nil
		for Name, Fn in pairs(Shortcuts) do
			if table.find(Keys[Name] or {}, Input.KeyCode) then
				Handler = Fn
			end
		end
		if Handler then
			task.spawn(Handler)
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value + 1, table.unpack(All))
end

-- The key on the button: E/R art on PC, the pad glyph on console, hidden on touch (KeybindIconManager).
local function AddKeyHint(Button, Name)
	local Keys = PlatformUiConfig.EggBuyKeys
	if not (Keys and Keys[Name]) then
		return
	end
	local Hint = Instance.new("ImageLabel")
	Hint.Name = "KeyHint"
	Hint.BackgroundTransparency = 1
	Hint.AnchorPoint = Vector2.new(0.5, 0.5)
	Hint.Position = UDim2.fromScale(-0.03, 0.5) -- straddling the left edge, clear of the label
	-- Square, sized off the button's HEIGHT on both sides (an aspect constraint inside a 0-wide box
	-- collapsed it to 0x0).
	Hint.SizeConstraint = Enum.SizeConstraint.RelativeYY
	Hint.Size = UDim2.fromScale(0.78, 0.78)
	Hint.ZIndex = 12
	Hint.Parent = Button
	-- CONTROLLER GLYPHS ONLY (v3.9.454) [Marc: "hide PC player keybinds from the eggs"]. Bound to the pad
	-- keys alone, so KeybindIconManager finds no keyboard art on PC and hides the image there - the X / Y
	-- glyph still shows on a controller. The E / R shortcuts themselves keep working on PC, just unlabelled.
	local PadKeys = {}
	for _, Key in ipairs(Keys[Name]) do
		if Key.Name:match("^Button") then
			table.insert(PadKeys, Key)
		end
	end
	KeybindIconManager.BindImageToKeybind(Hint, PadKeys, false)
end

local function CloseMenu()
	UnbindShortcuts()
	if Menu then
		Menu.Visible = false
	end
	if SpinConnection then
		SpinConnection:Disconnect()
		SpinConnection = nil
	end
end

local function ShowEgg(Egg)
	-- THE EGG'S PICTURE (v3.9.336): an ImageLabel with the egg's Image replaced the spinning 3D view. The
	-- viewport path below is kept for any menu that still has an EggView.
	local Picture = Menu.Inner:FindFirstChild("EggImage")
	if Picture then
		Picture.Image = Egg.Image or ""
		-- NO ICON (v3.9.382): show the egg's 3D model in the picture's place instead of a blank.
		local OldView = Picture:FindFirstChild("ModelView")
		if OldView then
			OldView:Destroy()
		end
		if not Egg.Image then
			local Folder = GameAssets():FindFirstChild(EggConfig.EggFolder)
			local Template = Folder and Folder:FindFirstChild(Egg.Model)
			if Template then
				local View = Instance.new("ViewportFrame")
				View.Name = "ModelView"
				View.BackgroundTransparency = 1
				View.Size = UDim2.fromScale(1, 1)
				View.Ambient = Color3.fromRGB(200, 200, 200)
				View.LightDirection = Vector3.new(-1, -1.5, -1)
				View.ZIndex = Picture.ZIndex
				local Model = Template:Clone()
				local Pivot = Model:GetPivot()
				Model:PivotTo(CFrame.new(Pivot.Position):ToObjectSpace(Pivot))
				Model.Parent = View
				local Centre, Size = Model:GetBoundingBox()
				local Camera = Instance.new("Camera")
				Camera.FieldOfView = 35
				Camera.CFrame = CFrame.lookAt(Centre.Position + Vector3.new(0, Size.Y * 0.08, math.max(Size.X, Size.Y, Size.Z) * 1.9), Centre.Position)
				Camera.Parent = View
				View.CurrentCamera = Camera
				View.Parent = Picture
			end
		end
		return
	end
	local View = Menu.Inner:FindFirstChild("EggView")
	if not View then
		return
	end
	for _, Child in ipairs(View:GetChildren()) do
		if Child:IsA("Model") or Child:IsA("Camera") then
			Child:Destroy()
		end
	end
	local Folder = GameAssets():FindFirstChild(EggConfig.EggFolder)
	local Template = Folder and Folder:FindFirstChild(Egg.Model)
	if not Template then
		return
	end
	local Model = Template:Clone()
	local Pivot = Model:GetPivot()
	local Upright = CFrame.new(Pivot.Position):ToObjectSpace(Pivot) -- the egg's pivot is rotated
	Model:PivotTo(Upright)
	Model.Parent = View
	local Centre, Size = Model:GetBoundingBox()
	local Offset = Centre.Position
	local Camera = Instance.new("Camera")
	Camera.FieldOfView = 40
	Camera.CFrame = CFrame.lookAt(Offset + Vector3.new(0, Size.Y * 0.1, math.max(Size.X, Size.Y, Size.Z) * 1.9), Offset)
	Camera.Parent = View
	View.CurrentCamera = Camera
	-- A slow spin while the menu is open.
	local Angle = 0
	SpinConnection = RunService.RenderStepped:Connect(function(Delta)
		Angle += Delta * 0.8
		if Model.Parent then
			Model:PivotTo(CFrame.new(Offset) * CFrame.Angles(0, Angle, 0) * CFrame.new(-Offset) * Upright)
		end
	end)
end

-- POSSIBLE PETS (v3.9.368): hovering the egg's picture shows a panel beside the menu listing each pet the
-- egg can hatch - a small 3D pet, its name in its rarity's colours, and its chance - rarest last. Tapping
-- the picture toggles it on touch screens. EggBuyMenu.ChancesPanel with a RowTemplate.
local RarityConfig = require(CONFIG:WaitForChild("Content"):WaitForChild("RarityConfig"))
local ChancesBound = false

local function ChancesPanel()
	return Menu and Menu:FindFirstChild("ChancesPanel")
end

local function FormatChance(Percent)
	if Percent % 1 == 0 then
		return string.format("%d%%", Percent)
	end
	return (string.format("%.2f", Percent):gsub("0+$", ""):gsub("%.$", "")) .. "%"
end

local function ShowRowPet(View, PetId)
	View:ClearAllChildren()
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
			Part.CastShadow = false
		elseif Part:IsA("LuaSourceContainer") then
			Part:Destroy()
		end
	end
	Pet:PivotTo(CFrame.Angles(0, math.pi + math.rad(25), 0))
	local Centre, Size = Pet:GetBoundingBox()
	Pet:PivotTo(CFrame.new(-Centre.Position) * Pet:GetPivot())
	Pet.Parent = World
	local Camera = Instance.new("Camera")
	Camera.FieldOfView = 40
	local Reach = math.max(Size.X, Size.Y, Size.Z)
	Camera.CFrame = CFrame.lookAt(Vector3.new(0, Reach * 0.2, Reach * 1.35), Vector3.new(0, Reach * 0.02, 0))
	Camera.Parent = View
	View.CurrentCamera = Camera
end

local function BuildChances(Egg)
	local Panel = ChancesPanel()
	-- The rows live in Inner.Content since v3.9.376 (the panel got the menu's inner look); older layouts
	-- kept them straight in the panel.
	local Content = Panel and (Panel:FindFirstChild("Content", true) or Panel)
	local RowTemplate = Content and Content:FindFirstChild("RowTemplate")
	if not RowTemplate then
		return
	end
	-- ALWAYS SHOWN beside the menu (v3.9.375) - no hover needed.
	Panel.Visible = true
	RowTemplate.Visible = false
	for _, Child in ipairs(Content:GetChildren()) do
		-- "_Row" too (v3.9.383): rows left over from a Studio preview never survive into the game.
		if Child:IsA("Frame") and (Child.Name:match("^Row_") or Child.Name:match("^_Row")) then
			Child:Destroy()
		end
	end
	local Total = 0
	for _, Entry in ipairs(Egg.Pets) do
		Total += Entry.Weight
	end
	local Sorted = table.clone(Egg.Pets)
	table.sort(Sorted, function(A, B)
		return A.Weight > B.Weight
	end)
	for Index, Entry in ipairs(Sorted) do
		local Info = EggConfig.Pets[Entry.Pet]
		if Info then
			local Tier = RarityConfig.Get(Info.Rarity or RarityConfig.Default)
			local Row = RowTemplate:Clone()
			Row.Name = "Row_" .. Index
			Row.LayoutOrder = 10 + Index
			Row.Visible = true
			Row.PetName.Text = Info.DisplayName
			Row.PetName.TextColor3 = Color3.new(1, 1, 1)
			local Gradient = Row.PetName:FindFirstChildOfClass("UIGradient") or Instance.new("UIGradient")
			Gradient.Color = Tier.TextGradient
			Gradient.Rotation = Tier.TextGradientRotation or 90
			Gradient.Parent = Row.PetName
			local Stroke = Row.PetName:FindFirstChildOfClass("UIStroke")
			if Stroke and Tier.TextStroke then
				Stroke.Color = Tier.TextStroke
			end
			Row.Chance.Text = FormatChance(Total > 0 and Entry.Weight / Total * 100 or 0)
			Row.Parent = Content
			-- HOVER (v3.9.447): the same info panel as a pet card in the inventory - name, "Pet", perk.
			pcall(function()
				local Hints = require(script.Parent.Parent:WaitForChild("Inventory"):WaitForChild("InventoryHintController"))
				Hints.BindText(Row, Info.DisplayName, Info.Perk or "", "Pet")
			end)
			ShowRowPet(Row.View, Entry.Pet)
		end
	end
end

-- The panel is part of the menu now (v3.9.375): it shows and hides WITH it (it is a child of the menu
-- frame), so there is no hover to bind any more. Kept as a no-op so callers stay unchanged.
local function BindChancesHover()
	ChancesBound = true
end

-- THE PRICE NUMBER ONLY (v3.9.428) [Marc: "for buying robux eggs the text label has 2 robux icons"].
-- FormatProductCost returns " <glyph> 49" - its own Robux glyph - and the buttons put RobuxGlyph in front
-- of it again. The number is read off its answer (still called: it is what waits for and loads the live
-- price); "Error" or nothing falls back to the config price. The same fix MysteryShop/Merchant made.
local function RobuxNumber(Product, Fallback)
	if Product then
		local Ok, Cost = pcall(PurchaseController.FormatProductCost, Product)
		local Number = Ok and type(Cost) == "string" and Cost:match("(%d[%d%.,]*%a?)%s*$")
		if Number then
			return Number
		end
	end
	return tostring(Fallback or "")
end

-- THE PITY BAR (v3.9.570 LIVE HOTFIX): hatches toward this egg's guaranteed Legendary (EggConfig.Pity), on
-- EggBuyMenu.Inner.PityBar - a clone of the FriendshipBar, so it is a FillClip bar in the menus' own style.
-- The server owns the count; this only draws the mirrored attribute, and redraws when it changes.
local PityEgg = nil
local PityWatched = false
local function UpdatePity(EggId)
	local Bar = Menu and Menu.Inner:FindFirstChild("PityBar")
	local Pity = EggConfig.Pity
	if not Bar or not Pity then
		return
	end
	PityEgg = EggId
	local Has = EggId ~= nil and EggConfig.HasPity(EggId)
	Bar.Visible = Has
	if not Has then
		return
	end
	local Limit = tonumber(Pity.Hatches) or 50
	local Count = math.clamp(EggConfig.GetPityCount(LocalPlayer, EggId), 0, Limit)
	local Fill = Bar:FindFirstChild("Fill", true)
	if Fill then
		Fill.Size = UDim2.fromScale(Count / Limit, 1)
	end
	local Label = Bar:FindFirstChild("Label")
	if Label then
		local Left = Limit - Count
		Label.Text = Left <= 1 and ("Next hatch: guaranteed " .. Pity.Rarity .. "!")
			or string.format("Guaranteed %s in %d hatches", Pity.Rarity, Left)
	end
	if not PityWatched then
		PityWatched = true
		LocalPlayer:GetAttributeChangedSignal(Pity.Attribute or "EggPity"):Connect(function()
			if PityEgg and Menu and Menu.Visible then
				UpdatePity(PityEgg)
			end
		end)
	end
end

local function OpenMenu(EggId)
	local Egg = EggConfig.Eggs[EggId]
	if not (Menu and Egg) or Playing then
		return
	end
	UpdatePity(EggId)
	Menu.Header.Text = string.upper(Egg.DisplayName)
	BindChancesHover()
	BuildChances(Egg)
	local Question = Menu.Inner:FindFirstChild("Question")
	if Question then
		Question.Text = "Would you like to buy a " .. Egg.DisplayName .. "?"
	end

	local Options = Menu.Inner:FindFirstChild("Options")
	local Template = Options and Options:FindFirstChild("OptionTemplate")
	if not Template then
		return
	end
	for _, Child in ipairs(Options:GetChildren()) do
		if Child:IsA("Frame") and Child ~= Template then
			Child:Destroy()
		end
	end

	-- A fresh menu: last time's shortcuts go (the prompts come back on CloseMenu, not here).
	table.clear(Shortcuts)

	local function AddOption(Order, PriceText, ShowGem, Label, OnClick, Style, SaveText, Shortcut)
		local Option = Template:Clone()
		if Shortcut then
			Shortcuts[Shortcut] = OnClick
			AddKeyHint(Option.Button, Shortcut)
		end
		Option.Name = "Option" .. Order
		Option.Visible = true
		Option.LayoutOrder = Order
		Option.PriceRow.Price.Text = PriceText
		Option.PriceRow.Gem.Visible = ShowGem
		Option.Button.TextLabel.Text = Label
		-- The savings badge on a bundle (v3.9.382): "SAVE 33%" tilted on the button's corner.
		local SaveTag = Option.Button:FindFirstChild("SaveTag")
		if SaveTag then
			SaveTag.Visible = SaveText ~= nil
			SaveTag.Text = SaveText or ""
		end
		if type(Style) == "table" then
			-- A custom look (the Robux button): gradient and outline straight from EggConfig.
			local Gradient = Option.Button:FindFirstChildOfClass("UIGradient")
			if Gradient and type(Style.Gradient) == "table" then
				Gradient.Color = ColorSequence.new(Style.Gradient[1], Style.Gradient[2] or Style.Gradient[1])
			end
			local Stroke = Option.Button:FindFirstChildOfClass("UIStroke")
			if Stroke and typeof(Style.Stroke) == "Color3" then
				Stroke.Color = Style.Stroke
			end
		elseif Style then
			pcall(MenuController.ButtonColor, Option.Button, Style)
		end
		local Actual = Option.Button:FindFirstChild("ActualButton")
		if Actual then
			MenuController.Buttonize(Actual, Option.Button:FindFirstChildOfClass("UIScale") or Option.Button, 1.06, { IconRotation = false })
			Actual.Activated:Connect(OnClick)
		end
		Option.Parent = Options
	end

	-- "LIMITED TIME!" beside the header for a limited egg (v3.9.382).
	local LimitedTag = Menu:FindFirstChild("LimitedTag")
	if LimitedTag then
		LimitedTag.Visible = Egg.Limited == true
	end

	-- ROBUX-ONLY EGG (v3.9.382): one button per product (1 egg, 3 eggs...), the bundle showing its saving
	-- against buying singles. No Gem buttons.
	if Egg.RobuxOnly and type(Egg.RobuxOptions) == "table" then
		local Single = nil
		for _, Option in ipairs(Egg.RobuxOptions) do
			if Option.Count == 1 then
				Single = tonumber(Option.Price)
			end
		end
		for Index, Option in ipairs(Egg.RobuxOptions) do
			local Registered = (tonumber(MarketInfo.Products and MarketInfo.Products[Option.Product]) or 0) > 0
			local Shown = RobuxNumber(Registered and Option.Product, Option.Price)
			local SaveText = nil
			if Single and (Option.Count or 1) > 1 and tonumber(Option.Price) then
				local Full = Single * Option.Count
				local Saved = Full - tonumber(Option.Price)
				if Saved > 0 then
					SaveText = "SAVE " .. math.floor(Saved / Full * 100 + 0.5) .. "%"
				end
			end
			AddOption(Index, RobuxGlyph .. " " .. Shown, false, "BUY " .. (Option.Count or 1), function()
				if not Registered then
					Toast("Coming soon!")
					return
				end
				CloseMenu()
				pcall(PurchaseController.PromptProduct, Option.Product)
			end, EggConfig.RobuxButtonStyle or 3, SaveText)
		end
		ShowEgg(Egg)
		Menu.Visible = true
		PlayUiSound("MenuPopUp")
		return
	end

	-- THE FREE FIRST EGG (v3.9.425): one green FREE button, nothing else.
	if IsFreeEgg(EggId) then
		if Question then
			Question.Text = "Your first " .. Egg.DisplayName .. " is FREE!"
		end
		AddOption(1, "FREE", false, "HATCH", function()
			CloseMenu()
			TryOpen(EggId, 1)
		end, FirstEgg.ButtonStyle or {
			Gradient = { Color3.fromRGB(85, 220, 110), Color3.fromRGB(170, 255, 120) },
			Stroke = Color3.fromRGB(20, 90, 35),
		}, nil, "One")
		ShowEgg(Egg)
		Menu.Visible = true
		BindShortcuts()
		PlayUiSound("MenuPopUp")
		return
	end

	-- Gem buttons: Price x Amount, no discount.
	for Index, Amount in ipairs(EggConfig.BuyAmounts or { 1 }) do
		local Total = math.floor(tonumber(Egg.Price) or 0) * Amount
		AddOption(Index, tostring(Total), true, "BUY " .. Amount, function()
			CloseMenu()
			TryOpen(EggId, Amount)
		end, nil, nil, (Amount == 1 and "One") or (Amount == 3 and "Three") or nil)
	end

	-- Robux: one egg, through the developer product once it is registered.
	if Egg.RobuxProduct and Egg.RobuxPrice then
		local Registered = (tonumber(MarketInfo.Products and MarketInfo.Products[Egg.RobuxProduct]) or 0) > 0
		local Shown = RobuxNumber(Registered and Egg.RobuxProduct, Egg.RobuxPrice)
		AddOption(99, RobuxGlyph .. " " .. Shown, false, "BUY 1", function()
			if not Registered then
				Toast("Coming soon!")
				return
			end
			-- ONE PRODUCT FOR EVERY EGG (v3.9.381): tell the server which egg this is BEFORE the prompt, so the
			-- purchase pays this egg. No prompt if the server says no (e.g. the biome isn't open).
			local Choose = ReplicatedStorage.Communication.GAME.Pets:FindFirstChild("ChooseRobuxEgg")
			if Choose then
				local Ok, Result = pcall(function()
					return Choose:InvokeServer(EggId)
				end)
				if not (Ok and type(Result) == "table" and Result.Ok) then
					Toast("Could not start that purchase - try again")
					return
				end
			end
			CloseMenu()
			pcall(PurchaseController.PromptProduct, Egg.RobuxProduct)
		end, EggConfig.RobuxButtonStyle or 3)
	end

	ShowEgg(Egg)
	Menu.Visible = true
	BindShortcuts()
	PlayUiSound("MenuPopUp")
end

-- An egg display: any Model tagged EggConfig.DisplayTag with an EggId attribute gets an Open prompt.
local Bound = setmetatable({}, { __mode = "k" })
local Spinning = {}

-- BIOME LOCKS (v3.9.358). An egg is open when its biome is: the first biome always, any other once the
-- biome BEFORE it in BiomeConfig.Order has had its Mega Tree beaten - the same rule EggService enforces.
-- MegaTreesDefeated is fetched once and followed (PlayerDataClient), so beating the tree unlocks the egg
-- on the spot.
local Defeated = {}
Locks = {} -- Display -> { Egg, Prompt, Highlight }

function IsEggBiomeOpen(Egg)
	-- CREATIVE MODE OPENS EVERY EGG (v3.9.465) [Marc: "/creative should unlock all the eggs"] - the same
	-- bypass EggService makes, read from the replicated CreativeMode attribute.
	if CreativeModeConfig.IsActive(LocalPlayer) then
		return true
	end
	local Order = BiomeConfig.Order or {}
	local Index = table.find(Order, Egg.Biome)
	if not Index then
		return false
	end
	if Index == 1 then
		return true
	end
	return Defeated[Order[Index - 1]] == true
end

function RefreshLocks()
	for Display, Lock in pairs(Locks) do
		if not Display.Parent then
			Locks[Display] = nil
		else
			local Open = IsEggBiomeOpen(Lock.Egg)
			-- ONE HIGHLIGHT ON THE MODEL AT A TIME (v3.9.397) [Marc: "make the locked eggs blacked out"]. They
			-- already were meant to be, but Roblox draws only ONE Highlight per object, and with both on the
			-- display it drew the DISABLED outline - so the black LockedHighlight never showed (measured:
			-- removing the outline turned a locked egg black at once). Toggling Enabled is not enough; the
			-- one not in use is taken off the model and parented back when it is needed.
			if Lock.Highlight then
				Lock.Highlight.Enabled = not Open
				Lock.HighlightHome = Lock.HighlightHome or Lock.Highlight.Parent
				Lock.Highlight.Parent = (not Open) and Lock.HighlightHome or nil
			end
			if Lock.Outline and Lock.Highlight then
				Lock.Outline.Enabled = Open -- the normal outline once unlocked (v3.9.360)
				Lock.OutlineHome = Lock.OutlineHome or Lock.Outline.Parent
				Lock.Outline.Parent = Open and Lock.OutlineHome or nil
			end
			Lock.Prompt.ActionText = (Open and IsFreeEgg(Lock.EggId)) and "Open FREE Egg" or (Open and "Open Egg" or "Locked")
		end
	end
end

local function WatchDefeated()
	task.spawn(function()
		local Ok, Value = pcall(function()
			return PlayerDataClient.Get("MegaTreesDefeated")
		end)
		if Ok and type(Value) == "table" then
			Defeated = Value
			RefreshLocks()
		end
	end)
	pcall(function()
		PlayerDataClient.BindToUpdate("MegaTreesDefeated"):Connect(function(Value)
			Defeated = type(Value) == "table" and Value or {}
			RefreshLocks()
		end)
	end)
	-- Creative mode turning on or off locks and unlocks the displays on the spot.
	LocalPlayer:GetAttributeChangedSignal(CreativeModeConfig.AttributeName):Connect(RefreshLocks)
end

local function BindDisplay(Display)
	if Bound[Display] or not Display:IsA("Model") or not Display:IsDescendantOf(workspace) then
		return
	end
	local EggId = Display:GetAttribute("EggId")
	local Egg = EggConfig.Eggs[EggId]
	if not Egg then
		return
	end
	Bound[Display] = true
	-- A part named EggPrompt inside the display (an invisible spot beside the egg) carries the prompt when
	-- there is one, so it sits where players walk up rather than inside the egg.
	local Anchor = Display:FindFirstChild("EggPrompt", true) or Display.PrimaryPart or Display:FindFirstChildWhichIsA("BasePart", true)
	if not Anchor then
		return
	end
	local Prompt = Instance.new("ProximityPrompt")
	Prompt.Name = "EggPrompt"
	-- THE GAME'S PROMPT LOOK (v3.9.333): RIVET's custom prompt, exactly as the Enchantments shop's - Custom
	-- style, the RivetCustomPrompt attribute, an action label and no object text.
	Prompt.Style = Enum.ProximityPromptStyle.Custom
	Prompt:SetAttribute("RivetCustomPrompt", true)
	Prompt.ObjectText = ""
	Prompt.ActionText = "Open Egg"
	Prompt.KeyboardKeyCode = Enum.KeyCode.E
	Prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
	Prompt.Exclusivity = Enum.ProximityPromptExclusivity.OnePerButton
	Prompt.ClickablePrompt = true
	Prompt.MaxActivationDistance = EggConfig.PromptDistance or 12
	Prompt.RequiresLineOfSight = false
	Prompt.HoldDuration = 0
	Prompt.Parent = Anchor
	Prompt.Triggered:Connect(function(Who)
		if Who ~= LocalPlayer then
			return
		end
		-- LOCKED (v3.9.358): the egg's biome is not open yet - say how to open it instead.
		if not IsEggBiomeOpen(Egg) then
			pcall(function()
				ToastsService:SpawnNotification("Unlock the " .. tostring(Egg.Biome) .. " to open this egg!", 3, Color3.fromRGB(255, 75, 78), LocalPlayer)
			end)
			return
		end
		OpenMenu(EggId)
	end)
	-- A display with a LockedHighlight shows blacked out until its biome opens (RefreshLocks).
	-- ...and its normal outline (a Highlight named "Highlight", like the Grasslands egg's) takes over once open.
	Locks[Display] = {
		Egg = Egg,
		EggId = EggId,
		Prompt = Prompt,
		Highlight = Display:FindFirstChild("LockedHighlight", true),
		Outline = Display:FindFirstChild("Highlight"),
	}
	RefreshLocks()

	-- SPIN AND BOB (v3.9.339): the egg on display turns slowly and floats up and down, on this client only.
	-- Only the egg's own parts move - the EggPrompt part stays put so the prompt does not wander.
	local Parts, Offsets = {}, {}
	local Min, Max
	for _, Part in ipairs(Display:GetDescendants()) do
		if Part:IsA("BasePart") and Part.Name ~= "EggPrompt" then
			table.insert(Parts, Part)
			local P = Part.Position
			Min = Min and Min:Min(P) or P
			Max = Max and Max:Max(P) or P
		end
	end
	if #Parts > 0 then
		local Centre = CFrame.new((Min + Max) / 2)
		for Index, Part in ipairs(Parts) do
			Offsets[Index] = Centre:ToObjectSpace(Part.CFrame)
		end
		-- Measured from the prompt part (which stays still and moves with the plot), so the egg follows the
		-- plot if it is ever moved or animated rather than staying where it was first seen.
		local Ref = Display:FindFirstChild("EggPrompt", true)
		local Spot = Ref and Ref:IsA("BasePart") and CFrame.new(Ref.Position):ToObjectSpace(Centre) or nil
		Spinning[Display] = { Parts = Parts, Offsets = Offsets, Centre = Centre, Ref = Spot and Ref, Spot = Spot, Phase = math.random() * 10 }
	end
end

-- One loop moves every display egg that is in the world and near the camera.
local function StartSpinLoop()
	local Settings = EggConfig.DisplaySpin or {}
	local TurnSpeed = math.rad(Settings.DegreesPerSecond or 45)
	local BobHeight = Settings.BobHeight or 0.35
	local BobSpeed = Settings.BobSpeed or 1.6
	local Range = Settings.Range or 150
	RunService.RenderStepped:Connect(function()
		local T = os.clock()
		-- Read here (v3.9.361): there is no module-level Camera, so this was an undefined global - nil -
		-- and the loop threw "attempt to index nil with 'CFrame'" every frame once a display egg existed.
		local Camera = workspace.CurrentCamera
		if not Camera then
			return
		end
		local CamPos = Camera.CFrame.Position
		-- A limited egg's "LIMITED TIME!" sign pulses gently (v3.9.382).
		local Pulse = 1 + math.sin(T * 3) * 0.06
		for Display in pairs(Spinning) do
			local Sign = Display:FindFirstChild("LimitedSign")
			local Text = Sign and Sign:FindFirstChild("Text")
			local Scale = Text and Text:FindFirstChildOfClass("UIScale")
			if Scale then
				Scale.Scale = Pulse
			end
		end
		for Display, S in pairs(Spinning) do
			if not Display:IsDescendantOf(workspace) then
				Spinning[Display] = nil
				Bound[Display] = nil
			else
				local Centre = S.Ref and (CFrame.new(S.Ref.Position) * S.Spot) or S.Centre
				if (Centre.Position - CamPos).Magnitude < Range then
				local Motion = Centre * CFrame.new(0, math.sin((T + S.Phase) * BobSpeed) * BobHeight, 0) * CFrame.Angles(0, (T + S.Phase) * TurnSpeed, 0)
				local Frames = table.create(#S.Parts)
				for Index, Offset in ipairs(S.Offsets) do
					Frames[Index] = Motion * Offset
				end
				workspace:BulkMoveTo(S.Parts, Frames, Enum.BulkMoveMode.FireCFrameChanged)
				end
			end
		end
	end)
end

function EggOpenController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	FX = GameAssets():WaitForChild("EggOpenFX", 30)

	Screen = Instance.new("ScreenGui")
	Screen.Name = "EggOpen"
	Screen.ResetOnSpawn = false
	Screen.IgnoreGuiInset = true
	Screen.DisplayOrder = 40
	Screen.ZIndexBehavior = Enum.ZIndexBehavior.Global
	Screen.Parent = LocalPlayer:WaitForChild("PlayerGui")

	-- The buy menu.
	task.spawn(function()
		local GameUI = LocalPlayer:WaitForChild("PlayerGui"):WaitForChild("GameUI", 30)
		Menu = GameUI and GameUI:WaitForChild(EggConfig.MenuName or "EggBuyMenu", 30)
		if not Menu then
			warn("[EggOpen] GameUI.EggBuyMenu is missing - the egg prompt cannot open its menu")
			return
		end
		Menu.Visible = false
		local Template = Menu.Inner.Options:FindFirstChild("OptionTemplate")
		if Template then
			Template.Visible = false
		end
		local Close = Menu:FindFirstChild("Close")
		if Close then
			MenuController.Buttonize(Close, Close, 1.06, { IconRotation = false })
			Close.Activated:Connect(function()
				CloseMenu()
				PlayUiSound("MenuCancel")
			end)
		end
		-- Another menu opening closes this one; stop the spin with it.
		Menu:GetPropertyChangedSignal("Visible"):Connect(function()
			if not Menu.Visible then
				CloseMenu()
			end
		end)
	end)

	-- A Robux egg is granted on the server after the purchase; it tells this client to play the hatch.
	task.spawn(function()
		local Hatched = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Pets"):WaitForChild("EggHatched", 30)
		if Hatched then
			Hatched.OnClientEvent:Connect(function(EggId, PetIds)
				task.spawn(EggOpenController.Play, EggId, PetIds)
			end)
		end
	end)

	local Tag = EggConfig.DisplayTag
	CollectionService:GetInstanceAddedSignal(Tag):Connect(function(Display)
		task.defer(BindDisplay, Display)
	end)
	for _, Display in ipairs(CollectionService:GetTagged(Tag)) do
		BindDisplay(Display)
	end
	StartSpinLoop()
	WatchDefeated()
	LocalPlayer:GetAttributeChangedSignal(FirstEgg.Attribute or "FirstEggState"):Connect(RefreshLocks)
end

return EggOpenController
