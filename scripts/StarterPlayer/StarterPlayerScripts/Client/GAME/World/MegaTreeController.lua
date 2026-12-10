-- MegaTreeController.luau
-- Everything you see and hear when chopping a biome's Mega Tree.
--
-- THE SERVER OWNS THE COUNT. This draws what it is told: cracks, the highlight, the bar, the shake and
-- the death sequence. It predicts nothing, because a boss that visibly loses health and then snaps
-- back would be worse than one that lags a frame.
--
-- THE SWING IS NOT PLAYED HERE. ResourceNodeController already swings the held tool on input whatever
-- is in range, so a swing at the boss animates for free. This only sends the hit.
--
-- API:
--   MegaTreeController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local ClientRoot = script.Parent.Parent.Parent
local Shared = ReplicatedStorage:WaitForChild("Shared")

local MegaTreeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MegaTreeConfig"))
local BiomeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BiomeConfig"))
local MegaTreeCutsceneConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MegaTreeCutsceneConfig"))
local MegaTreeUtils = require(Shared:WaitForChild("GAME"):WaitForChild("World"):WaitForChild("MegaTreeUtils"))
-- RespawnAt is a server stamp, so the countdown has to be measured against the server's clock rather
-- than the player's own. See ServerClock.
local ServerClock = require(Shared:WaitForChild("GAME"):WaitForChild("Time"):WaitForChild("ServerClock"))
local EffectsFolder = ClientRoot:WaitForChild("GAME"):WaitForChild("Effects")
local FireworkEffect = require(EffectsFolder:WaitForChild("FireworkEffect"))
local MegaTreeCutscene = require(EffectsFolder:WaitForChild("MegaTreeCutscene"))
local MushroomCutscene = require(EffectsFolder:WaitForChild("MushroomCutscene"))
local MaterialPopEffect = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("MaterialPopEffect"))
local RewardsController = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Progression"):WaitForChild("RewardsController"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local EggConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("EggConfig"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

-- THE EGG A KILL UNLOCKS (v3.9.409). An egg opens when the biome BEFORE its own has had its Mega Tree beaten
-- (EggOpenController.IsEggBiomeOpen / EggService) - so the egg a kill unlocks is the one in the NEXT biome
-- of BiomeConfig.Order. Nil for the last biome, or a biome with no egg.
local function EggUnlockedBy(Biome)
	local Order = BiomeConfig.Order or {}
	local Index = table.find(Order, Biome)
	local NextBiome = Index and Order[Index + 1]
	if not NextBiome then
		return nil
	end
	for _, Egg in pairs(EggConfig.Eggs or {}) do
		if Egg.Biome == NextBiome then
			return Egg
		end
	end
	return nil
end

local MegaTreeController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local RequestHitRemote = nil

-- Biome -> { Hits, Total }
local Known = {}
local IsHolding = false
local LastRequestClock = 0
local Bar, BarFill, BarLabel, BarTitle = nil, nil, nil, nil
local BarHideClock = 0

local function GetRoot()
	local Character = LocalPlayer.Character
	return Character and Character:FindFirstChild("HumanoidRootPart")
end

-- The player's OWN tree for a biome. Islands are private clones, so this walks the local player's plot
-- rather than searching the whole workspace, which would find a neighbour's tree.
local function FindTree(Biome)
	local World = workspace:FindFirstChild("GAME")
	local Plots = World and World:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	local Land = Plot and Plot:FindFirstChild("Land")
	if not Land then
		return nil
	end

	return MegaTreeUtils.FindTree(Land, Biome)
end

-- The nearest Mega Tree in range, and its biome.
local function GetTreeInRange()
	local Root = GetRoot()
	if not Root then
		return nil, nil
	end

	local Range = tonumber(MegaTreeConfig.ChopRange) or 20
	for Biome in pairs(BiomeConfig.MegaTreePlots or {}) do
		local Entry = Known[Biome]
		-- A tree already at full hits is skipped: it is dead and waiting to be cleaned up.
		if not Entry or Entry.Hits < Entry.Total then
			local Tree = FindTree(Biome)
			if Tree then
				-- FLAT distance. Measuring to the pivot put the trunk you are touching 24 studs away.
				local Distance = MegaTreeUtils.GetFlatDistance(Tree, Root.Position)
				if Distance and Distance <= Range then
					return Tree, Biome
				end
			end
		end
	end

	return nil, nil
end

local function PlaySound(Name, Parent, PitchVariance, BasePitch)
	if not Name then
		return
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(Name, true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	local Sound = Template:Clone()
	-- Parented to a PART so it has falloff. A Sound on a Model plays globally at full volume, which is
	-- the trap the minecart and the lucky block both hit.
	Sound.Parent = Parent
	Sound.RollOffMinDistance = tonumber(MegaTreeConfig.SoundMinDistance) or 20
	Sound.RollOffMaxDistance = tonumber(MegaTreeConfig.SoundMaxDistance) or 250

	-- BasePitch carries the escalation; the variance is jitter on top so repeated hits do not sound
	-- machine-stamped.
	local Pitch = tonumber(BasePitch) or 1
	if PitchVariance and PitchVariance > 0 then
		Pitch += (math.random() * 2 - 1) * PitchVariance
	end
	Sound.PlaybackSpeed = math.max(0.1, Pitch)

	Sound:Play()
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 4))
end

local function GetTrunk(Tree)
	local Inner = Tree:FindFirstChild(MegaTreeConfig.InnerModelName or "MegaTree")
	local Trunk = Inner and Inner:FindFirstChild(MegaTreeConfig.TrunkName or "Trunk")
	if Trunk and Trunk:IsA("BasePart") then
		return Trunk
	end

	return Tree:FindFirstChildWhichIsA("BasePart", true)
end

-- How many crack meshes should be showing at this many hits.
local function StagesFor(Hits)
	local Per = math.max(1, math.floor(tonumber(MegaTreeConfig.HitsPerStage) or 2))
	return math.floor(Hits / Per)
end

local function CountStages(Tree)
	local Prefix = MegaTreeConfig.StagePrefix or "Stage"
	local Count = 0
	for _, Child in ipairs(Tree:GetChildren()) do
		if Child:IsA("BasePart") and Child.Name:match("^" .. Prefix .. "%d+$") then
			Count += 1
		end
	end
	return Count
end

-- Reveals cracks up to the current damage, and pulls the highlight toward opaque in step with them.
--
-- Written as an ABSOLUTE state rather than "show the next one", so a dropped or out-of-order update
-- cannot leave the tree showing the wrong number of cracks.
local function ApplyDamage(Tree, Hits, Total)
	local Prefix = MegaTreeConfig.StagePrefix or "Stage"
	local StageCount = CountStages(Tree)
	local Wanted = math.clamp(StagesFor(Hits), 0, StageCount)

	for Index = 1, StageCount do
		local Part = Tree:FindFirstChild(Prefix .. Index)
		if Part and Part:IsA("BasePart") then
			Part.Transparency = Index <= Wanted and 0 or 1
		end
	end

	local Trunk = GetTrunk(Tree)
	local Highlight = Trunk and Trunk:FindFirstChildOfClass("Highlight")
	if Highlight then
		-- Driven off HITS rather than stages, so it climbs smoothly rather than in twenty jumps, and
		-- lands exactly on opaque as the last crack appears.
		local From = tonumber(MegaTreeConfig.HighlightFrom) or 1
		local To = tonumber(MegaTreeConfig.HighlightTo) or 0
		local Fraction = math.clamp(Hits / math.max(1, Total), 0, 1)
		local Target = From + (To - From) * Fraction

		TweenService:Create(
			Highlight,
			TweenInfo.new(tonumber(MegaTreeConfig.HighlightTweenSeconds) or 0.25, Enum.EasingStyle.Quad),
			{ FillTransparency = Target }
		):Play()
	end
end

-- How hard feedback should hit at this much damage, from EscalationStart to EscalationEnd.
--
-- Exponent above 1 keeps the early hits restrained and makes the last few land hard, so the tree reads
-- as giving way rather than ramping evenly from the first swing.
local function Escalation(Hits, Total)
	local Fraction = math.clamp((tonumber(Hits) or 0) / math.max(1, tonumber(Total) or 1), 0, 1)
	local Curved = Fraction ^ (tonumber(MegaTreeConfig.EscalationExponent) or 1.7)
	local From = tonumber(MegaTreeConfig.EscalationStart) or 1
	local To = tonumber(MegaTreeConfig.EscalationEnd) or 2.6
	return From + (To - From) * Curved
end

-- The regular tree impact particles, thrown on the face being chopped.
--
-- Cloned to a throwaway rather than parented to the tree, so a burst still finishes if the tree is
-- removed under it.
local function PlayHitVfx(Tree, FromPosition, Scale)
	local Name = MegaTreeConfig.HitVfxName
	if not Name or Name == "" then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	if not GameAssets then
		return
	end

	-- Two folders, matching the node system: older effects live in Particles, newer ones in FX_Assets.
	local Folder = GameAssets:FindFirstChild(MegaTreeConfig.HitVfxFolderName or "Particles")
	local Template = Folder and Folder:FindFirstChild(Name)
	if not Template and MegaTreeConfig.HitVfxFallbackFolderName then
		local Fallback = GameAssets:FindFirstChild(MegaTreeConfig.HitVfxFallbackFolderName)
		Template = Fallback and Fallback:FindFirstChild(Name)
	end
	if not Template or not Template:IsA("BasePart") then
		warn(string.format("[MegaTree] hit VFX %q not found", tostring(Name)))
		return
	end

	local Anchor = MegaTreeUtils.GetAnchor(Tree)
	if not Anchor then
		return
	end

	-- Stepped back toward the player, so the burst lands on the face being hit rather than buried in
	-- the middle of a nineteen stud trunk.
	local Toward = Vector3.new(Anchor.X - FromPosition.X, 0, Anchor.Z - FromPosition.Z)
	local Origin = Vector3.new(Anchor.X, 0, Anchor.Z)
		+ Vector3.new(0, FromPosition.Y + (tonumber(MegaTreeConfig.HitVfxHeight) or 5), 0)
	if Toward.Magnitude > 0.001 then
		Origin -= Toward.Unit * (tonumber(MegaTreeConfig.HitVfxTowardChopper) or 9)
	end

	local Vfx = Template:Clone()
	Vfx.Anchored = true
	Vfx.CanCollide = false
	Vfx.CanQuery = false
	Vfx.CanTouch = false
	Vfx.CastShadow = false
	Vfx.Transparency = 1
	Vfx.CFrame = CFrame.new(Origin)

	local SizeScale = (tonumber(MegaTreeConfig.HitVfxSizeScale) or 2.2) * (Scale or 1)
	local Emitters = {}
	local Longest = 0

	for _, Descendant in ipairs(Vfx:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Descendant.Anchored = true
			Descendant.CanCollide = false
			Descendant.CanQuery = false
			Descendant.CanTouch = false
		elseif Descendant:IsA("ParticleEmitter") then
			table.insert(Emitters, Descendant)
			Descendant.Enabled = true
			Longest = math.max(Longest, Descendant.Lifetime.Max)

			-- Scaled by the escalation too, so late hits throw noticeably more debris.
			if SizeScale ~= 1 then
				local Keypoints = {}
				for _, Key in ipairs(Descendant.Size.Keypoints) do
					table.insert(Keypoints, NumberSequenceKeypoint.new(Key.Time, Key.Value * SizeScale, Key.Envelope * SizeScale))
				end
				Descendant.Size = NumberSequence.new(Keypoints)
			end
		end
	end

	if #Emitters == 0 then
		Vfx:Destroy()
		return
	end

	Vfx.Parent = workspace

	local Active = tonumber(MegaTreeConfig.HitVfxSeconds) or 0.12
	task.delay(Active, function()
		for _, Emitter in ipairs(Emitters) do
			if Emitter.Parent then
				Emitter.Enabled = false
			end
		end
	end)

	Debris:AddItem(Vfx, Active + Longest + 0.5)
end

-- A lean away from the blow and a spring back.
--
-- Driven by ONE tween on a value rather than stepped PivotTo calls. The old version walked twelve
-- task.wait steps, and task.wait floors at a frame - so it quantised and stuttered instead of
-- springing. It also captured the pivot at the start of each hit, so two overlapping wobbles could
-- take a leaned pose as "home" and let the tree drift.
--
-- HomePivot is captured ONCE per tree and reused, so the rest pose can never wander.
local HomePivots = setmetatable({}, { __mode = "k" })
local WobbleValues = setmetatable({}, { __mode = "k" })

local function WobbleTree(Tree, FromPosition, Scale)
	local Home = HomePivots[Tree]
	if not Home then
		local Ok, Pivot = pcall(function()
			return Tree:GetPivot()
		end)
		if not Ok then
			return
		end
		Home = Pivot
		HomePivots[Tree] = Home
	end

	local Degrees = (tonumber(MegaTreeConfig.HitWobbleDegrees) or 0.9) * (Scale or 1)
	local Seconds = tonumber(MegaTreeConfig.HitWobbleSeconds) or 0.28

	local Away = Vector3.new(Home.Position.X - FromPosition.X, 0, Home.Position.Z - FromPosition.Z)
	if Away.Magnitude < 0.001 then
		return
	end

	local Axis = Vector3.yAxis:Cross(Away.Unit)
	if Axis.Magnitude < 0.001 then
		return
	end
	Axis = Axis.Unit

	-- One reusable driver per tree. A second hit retargets the SAME value rather than starting a
	-- competing task, so hits blend instead of fighting.
	local Value = WobbleValues[Tree]
	if not Value or not Value.Parent then
		Value = Instance.new("NumberValue")
		Value.Name = "_MegaTreeWobble"
		Value.Parent = Tree
		WobbleValues[Tree] = Value

		Value:GetPropertyChangedSignal("Value"):Connect(function()
			local Current = HomePivots[Tree]
			local LocalAxis = Value:GetAttribute("Axis")
			if not Current or typeof(LocalAxis) ~= "Vector3" or not Tree.Parent then
				return
			end
			-- Always applied to HOME, never to the current pose, so error cannot accumulate.
			Tree:PivotTo(Current * CFrame.fromAxisAngle(LocalAxis, math.rad(Value.Value)))
		end)
	end

	Value:SetAttribute("Axis", Home:VectorToObjectSpace(Axis))
	Value.Value = Degrees

	-- Elastic back to rest: the overshoot is what makes it read as a springy trunk rather than a slide.
	TweenService:Create(
		Value,
		TweenInfo.new(Seconds, Enum.EasingStyle.Elastic, Enum.EasingDirection.Out),
		{ Value = 0 }
	):Play()
end

local function ShakeCamera(Studs, Seconds)
	Studs = tonumber(Studs) or 0
	Seconds = tonumber(Seconds) or 0
	if Studs <= 0 or Seconds <= 0 then
		return
	end

	-- Honours the player's own RIVET setting, the same as every other shake in the game.
	if LocalPlayer:GetAttribute("CameraShake") == false then
		return
	end

	task.spawn(function()
		local Camera = workspace.CurrentCamera
		if not Camera then
			return
		end

		local Elapsed = 0
		while Elapsed < Seconds do
			local Delta = RunService.RenderStepped:Wait()
			Elapsed += Delta
			local Falloff = 1 - (Elapsed / Seconds)
			Camera.CFrame = Camera.CFrame * CFrame.new(
				(math.random() * 2 - 1) * Studs * Falloff,
				(math.random() * 2 - 1) * Studs * Falloff,
				0
			)
		end
	end)
end

-- The health bar, built in code the first time it is needed.
--
-- DELIBERATELY PLAIN. It is here so there is something on screen to restyle in Studio - once it exists
-- under GameUI it is authored art like any other frame, and this function will find it rather than
-- rebuild it. Only Fill.Size and the label are written from here.
local function EnsureBar()
	if Bar and Bar.Parent then
		return Bar
	end

	local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local GameUI = PlayerGui and PlayerGui:FindFirstChild("GameUI")
	if not GameUI then
		return nil
	end

	local Name = MegaTreeConfig.BarGuiName or "MegaTreeBar"
	Bar = GameUI:FindFirstChild(Name)

	if not Bar then
		Bar = Instance.new("Frame")
		Bar.Name = Name
		Bar.AnchorPoint = Vector2.new(0.5, 0)
		Bar.Position = UDim2.new(0.5, 0, 0.04, 0)
		Bar.Size = UDim2.new(0.34, 0, 0.045, 0)
		Bar.BackgroundColor3 = Color3.fromRGB(28, 28, 32)
		Bar.BorderSizePixel = 0
		Bar.Visible = false

		local Corner = Instance.new("UICorner")
		Corner.CornerRadius = UDim.new(0.35, 0)
		Corner.Parent = Bar

		local Stroke = Instance.new("UIStroke")
		Stroke.Thickness = 3
		Stroke.Color = Color3.fromRGB(12, 12, 14)
		Stroke.Parent = Bar

		local Fill = Instance.new("Frame")
		Fill.Name = "Fill"
		Fill.Size = UDim2.fromScale(1, 1)
		Fill.BackgroundColor3 = Color3.fromRGB(216, 57, 57)
		Fill.BorderSizePixel = 0
		Fill.Parent = Bar

		local FillCorner = Instance.new("UICorner")
		FillCorner.CornerRadius = UDim.new(0.35, 0)
		FillCorner.Parent = Fill

		local Label = Instance.new("TextLabel")
		Label.Name = "Label"
		Label.Size = UDim2.fromScale(1, 1)
		Label.BackgroundTransparency = 1
		Label.Font = Enum.Font.GothamBold
		Label.TextScaled = true
		Label.TextColor3 = Color3.new(1, 1, 1)
		Label.ZIndex = 2
		Label.Text = ""
		Label.Parent = Bar

		local LabelStroke = Instance.new("UIStroke")
		LabelStroke.Thickness = 2
		LabelStroke.Color = Color3.fromRGB(12, 12, 14)
		LabelStroke.Parent = Label

		-- Sits BELOW the bar rather than inside it, so the numbers have the bar to themselves.
		local Title = Label:Clone()
		Title.Name = "Title"
		Title.AnchorPoint = Vector2.new(0.5, 0)
		Title.Position = UDim2.new(0.5, 0, 1, 6)
		Title.Size = UDim2.new(1, 0, 0.62, 0)
		Title.ZIndex = 1
		Title.Parent = Bar

		Bar.Parent = GameUI
	end

	BarFill = Bar:FindFirstChild("Fill", true)
	BarLabel = Bar:FindFirstChild("Label", true)
	-- Optional: the bar works with the count alone if the title has been removed or renamed.
	BarTitle = Bar:FindFirstChild("Title", true)
	return Bar
end

-- The authored bar is left VISIBLE in StarterGui so it can be seen while being restyled. Hidden once
-- on join, rather than trusting whatever state it was saved in.
local function HideBarOnJoin()
	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui", 20)
		local GameUI = PlayerGui and PlayerGui:WaitForChild("GameUI", 20)
		local Existing = GameUI and GameUI:FindFirstChild(MegaTreeConfig.BarGuiName or "MegaTreeBar")
		if Existing then
			Existing.Visible = false
		end
	end)
end

local function SetBar(Biome, Hits, Total)
	if not EnsureBar() then
		return
	end

	local Fraction = math.clamp(1 - (Hits / math.max(1, Total)), 0, 1)
	if BarFill then
		TweenService:Create(
			BarFill,
			TweenInfo.new(0.18, Enum.EasingStyle.Quad),
			{ Size = UDim2.fromScale(Fraction, 1) }
		):Play()
	end
	if BarLabel then
		-- Just the numbers, centred in the bar. The biome name lives on Title below it.
		BarLabel.Text = string.format("%d/%d", math.max(0, Total - Hits), Total)
	end
	if BarTitle then
		BarTitle.Text = string.format("%s Mega Tree", Biome)
	end

	Bar.Visible = true
	BarHideClock = 0
end

local function HideBar(AfterSeconds)
	if not Bar then
		return
	end
	BarHideClock = os.clock() + (tonumber(AfterSeconds) or 0)
end

-- THE FULL-SCREEN WHITE FLASH IS GONE. Removed at Marc's request: on every kill after the first the
-- screen washed to white and back for no narrative reason - the first kill has the void cutscene, and
-- a repeat kill of a farmable boss should not blind the player for five seconds.
--
-- What it also did, and what had to be kept, is HIDE THE TREE AT THE WHITEST POINT so it was never
-- seen popping out of existence. With no wash there is no white point to hide it under, so OnDestroyed
-- now hides it directly - see the note there about why the explosion still covers it.
--
-- Effects.ScreenFade is untouched and still owns the tween; the cutscene uses it for its own two
-- washes. Only this caller went. MegaTreeConfig.FlashSeconds / FlashInFraction / FlashHoldFraction are
-- now unread - left in place rather than deleted, so restoring the flash is one function again.

-- Both destruction emitters, burst up the length of the trunk.
--
-- Takes the tree's BOUNDING BOX rather than a single point. The model's pivot sits at the middle of
-- its own bounds, which for this tree is inside the leaves - a burst there is hidden by the canopy and
-- reads as nothing happening at all.
local function PlayDestroyVfx(Centre, Size)
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(MegaTreeConfig.DestroyVfxFolder or "FX_Assets")
	-- SECOND FOLDER, exactly as the hit path above does it: older effects live in Particles, newer
	-- ones in FX_Assets.
	--
	-- THIS FUNCTION ALSO PLAYS THE REGROW BURST. The call site swaps RegrowVfxNames into
	-- DestroyVfxNames and calls straight in here, and RegrowVfxNames is { "Tree Cutting VFX" } - which
	-- lives in Particles. Searching FX_Assets alone meant every mega-tree regrow warned "missing or not
	-- a BasePart" and skipped its burst, so the regrow effect never played at all.
	local Fallback = GameAssets
		and MegaTreeConfig.DestroyVfxFallbackFolder
		and GameAssets:FindFirstChild(MegaTreeConfig.DestroyVfxFallbackFolder)

	if not Folder and not Fallback then
		warn("[MegaTree] FX folder missing, no destruction burst")
		return
	end

	local Seconds = tonumber(MegaTreeConfig.DestroyVfxSeconds) or 0.7
	local Scale = math.max(1, tonumber(MegaTreeConfig.DestroyVfxScale) or 5)
	local Points = math.max(1, math.floor(tonumber(MegaTreeConfig.DestroyVfxBurstPoints) or 3))

	-- Parented to a throwaway anchored holder rather than the tree: the tree is removed part-way
	-- through the flash, and emitters inside it would go with it mid-burst.
	local Holder = Instance.new("Part")
	Holder.Name = "_MegaTreeVfx"
	Holder.Anchored = true
	Holder.CanCollide = false
	Holder.CanQuery = false
	Holder.CanTouch = false
	Holder.Transparency = 1
	Holder.Size = Vector3.one
	Holder.CFrame = CFrame.new(Centre)
	Holder.Parent = workspace

	local Bottom = Centre.Y - (Size.Y / 2)

	for _, Name in ipairs(MegaTreeConfig.DestroyVfxNames or {}) do
		local Template = (Folder and Folder:FindFirstChild(Name))
			or (Fallback and Fallback:FindFirstChild(Name))
		if not Template or not Template:IsA("BasePart") then
			warn(string.format("[MegaTree] FX %q missing or not a BasePart, skipped", tostring(Name)))
			continue
		end

		for Index = 1, Points do
			local Clone = Template:Clone()

			-- Set on the CLONE ITSELF, not just its descendants. GetDescendants does not include the
			-- part it is called on, so an earlier version left these untouched.
			Clone.Anchored = true
			Clone.CanCollide = false
			Clone.CanQuery = false
			Clone.CanTouch = false
			Clone.Transparency = 1
			-- Emitters fill the part's volume, so this is what makes the burst big enough to read against
			-- a 34 stud wide tree.
			Clone.Size = Template.Size * Scale

			-- Spread from the base upward, so the whole trunk bursts rather than one buried point.
			local Height = Bottom + (Size.Y * (Index - 0.5) / Points)
			Clone.CFrame = CFrame.new(Centre.X, Height, Centre.Z)
			Clone.Parent = Holder

			for _, Descendant in ipairs(Clone:GetDescendants()) do
				if Descendant:IsA("ParticleEmitter") then
					Descendant.Enabled = true
					task.delay(Seconds, function()
						if Descendant.Parent then
							Descendant.Enabled = false
						end
					end)
				end
			end
		end
	end

	-- Long enough for the last particle to finish rather than blinking them out mid-flight.
	Debris:AddItem(Holder, Seconds + 6)
end

-- Shows or hides the tree WITHOUT removing it.
--
-- The model is kept because MEGA_TRUNK - the stump that carries the respawn countdown - is a child of
-- it, so deleting the model would take the stump with it. Keeping it also means the regrow can tween
-- the real tree back rather than re-cloning one.
--
-- The trunk is the exact inverse of everything else: visible only while the tree is down.
local function SetTreeShown(Tree, Shown)
	local TrunkName = MegaTreeConfig.TrunkName or "MEGA_TRUNK"
	local Trunk = Tree:FindFirstChild(TrunkName, true)
	local StagePattern = "^" .. (MegaTreeConfig.StagePrefix or "Stage") .. "%d+$"

	for _, Descendant in ipairs(Tree:GetDescendants()) do
		-- THE CRACK MESHES ARE NOT REMEMBERED (v3.9.453) [Marc: "when the tree respawns after the 30min
		-- timer, the breaking effect appears again even though i haven't started cutting it"]. The tree is
		-- only ever hidden at FULL damage, so the "authored" transparency captured below was the cracks'
		-- revealed 0 - and the regrow restored every crack on a tree nobody had touched. Cracks belong to
		-- ApplyDamage alone: hidden here with the tree, and never switched back on by showing it.
		if Descendant:IsA("BasePart") and Descendant.Name:match(StagePattern) then
			if not Shown then
				Descendant.Transparency = 1
			end
			Descendant.CanCollide = false
		elseif Descendant:IsA("BasePart") and Descendant ~= Trunk then
			-- The authored transparency is remembered the first time it is hidden, so crack meshes -
			-- which are authored invisible - are not restored as visible.
			if Descendant:GetAttribute("AuthoredTransparency") == nil then
				Descendant:SetAttribute("AuthoredTransparency", Descendant.Transparency)
			end

			Descendant.Transparency = Shown and Descendant:GetAttribute("AuthoredTransparency") or 1
			Descendant.CanCollide = Shown and Descendant:GetAttribute("AuthoredTransparency") == 0

		-- EMITTERS have to be switched off separately.
		--
		-- Transparency does nothing to a ParticleEmitter, so the tree's falling-leaves effect carried on
		-- raining out of thin air above an invisible tree. Anything that emits is disabled with the
		-- model and restored with it.
		elseif Descendant:IsA("ParticleEmitter") or Descendant:IsA("Beam") or Descendant:IsA("Trail")
			or Descendant:IsA("Smoke") or Descendant:IsA("Fire") or Descendant:IsA("Sparkles")
		then
			-- Remembered like the transparencies, so one authored OFF is not switched on by a regrow.
			if Descendant:GetAttribute("AuthoredEnabled") == nil then
				Descendant:SetAttribute("AuthoredEnabled", Descendant.Enabled)
			end

			Descendant.Enabled = Shown and Descendant:GetAttribute("AuthoredEnabled") == true

			-- Clears particles already in flight, so the last handful do not drift down over the stump
			-- for a few seconds after the tree has gone.
			if not Shown and Descendant:IsA("ParticleEmitter") then
				Descendant:Clear()
			end
		end
	end

	if Trunk then
		Trunk.Transparency = Shown and 1 or 0
		Trunk.CanCollide = not Shown
		local Billboard = Trunk:FindFirstChild(MegaTreeConfig.TrunkBillboardName or "RespawnBillboard")
		if Billboard then
			Billboard.Enabled = not Shown
		end
	end
end

-- The stump countdown. One loop per biome, retired when the tree comes back.
local CountdownTokens = {}

local function RunCountdown(Biome, RespawnAt)
	CountdownTokens[Biome] = (CountdownTokens[Biome] or 0) + 1
	local Token = CountdownTokens[Biome]

	task.spawn(function()
		while CountdownTokens[Biome] == Token do
			local Tree = FindTree(Biome)
			local Trunk = Tree and Tree:FindFirstChild(MegaTreeConfig.TrunkName or "MEGA_TRUNK", true)
			local Billboard = Trunk and Trunk:FindFirstChild(MegaTreeConfig.TrunkBillboardName or "RespawnBillboard")
			local Label = Billboard and Billboard:FindFirstChild(MegaTreeConfig.TrunkTimeLabelName or "Time", true)

			local Left = math.max(0, (tonumber(RespawnAt) or 0) - ServerClock.Now())
			if Label then
				Label.Text = string.format("%d:%02d", math.floor(Left / 60), Left % 60)
			end

			if Left <= 0 then
				-- The SERVER decides when it is actually back; this only stops counting.
				return
			end

			task.wait(1)
		end
	end)
end

-- PUTTING THE STUMP BACK AFTER STREAMING TOOK IT AWAY.
--
-- Everything above hides the tree on the CLIENT, which is right - it has to happen on the exact white
-- frame of the kill flash, and only the client knows when that is. But none of it is replicated, and
-- this game runs with StreamingEnabled: move far enough from the island and the model streams out,
-- come back and it streams IN FRESH FROM THE SERVER with every client-side change gone.
--
-- MEASURED: hide the tree, go 6000 studs up, return six seconds later, and the trunk is back at
-- transparency 0 with its cached AuthoredTransparency attribute gone entirely. Nothing had touched
-- it - it was simply a different copy of the model.
--
-- The cutscene moves the player exactly 6000 studs, so the FIRST kill - the only kill that plays it -
-- always ended with a whole tree standing where the stump should be, which the server still
-- considered dead and refused every hit on. The same happens to anyone who merely walks far enough
-- away during the thirty minute respawn.
--
-- MegaTreeService now stamps the respawn time onto the model as an attribute, which IS replicated and
-- rides back in with it. This re-applies the stump from that.
--
-- IT ONLY EVER HIDES. Showing the tree again belongs to the regrow in OnRespawned; if this also
-- forced "shown" it would fight that animation frame by frame.
local DownWatched = setmetatable({}, { __mode = "k" })
local ApplyDownState

function ApplyDownState(Biome)
	local Tree = FindTree(Biome)
	if not Tree then
		return
	end

	local Attribute = MegaTreeConfig.DownAttribute or "MegaTreeDownUntil"

	-- Watched once per INSTANCE, and a stream-in is a new instance - which is exactly the case this
	-- whole function exists for, so it cannot be watched once per biome and forgotten. Weak keys, so a
	-- streamed-out model is not held alive by this table.
	if not DownWatched[Tree] then
		DownWatched[Tree] = true

		-- Parts arrive over several frames on a stream-in, so one pass when the model appears would
		-- hide only whatever had loaded by then.
		Tree.DescendantAdded:Connect(function()
			task.defer(ApplyDownState, Biome)
		end)
		Tree:GetAttributeChangedSignal(Attribute):Connect(function()
			task.defer(ApplyDownState, Biome)
		end)
	end

	local DownUntil = tonumber(Tree:GetAttribute(Attribute))
	if not DownUntil or ServerClock.Now() >= DownUntil then
		return
	end

	-- Already showing the stump. Without this the poll would re-run SetTreeShown and restart the
	-- countdown loop every tick for the whole thirty minutes.
	local Trunk = Tree:FindFirstChild(MegaTreeConfig.TrunkName or "MEGA_TRUNK", true)
	if Trunk and Trunk.Transparency == 0 then
		return
	end

	SetTreeShown(Tree, false)
	RunCountdown(Biome, DownUntil)
end

local function OnDestroyed(Biome, RespawnAt, Silent, FirstKill)
	local Tree = FindTree(Biome)

	-- SILENT is the join path: the tree fell before this player arrived, so the stump goes straight up
	-- with no flash, no fireworks and no sound. Only a kill they actually saw gets the sequence.
	if Silent then
		if Tree then
			SetTreeShown(Tree, false)
		end
		if RespawnAt then
			RunCountdown(Biome, RespawnAt)
		end
		return
	end
	local Centre, Size = nil, nil
	if Tree then
		local Ok, Frame, Extents = pcall(function()
			return Tree:GetBoundingBox()
		end)
		if Ok and Frame then
			Centre, Size = Frame.Position, Extents
		end
	end

	-- Sounds go on their OWN holder, not on the trunk.
	--
	-- The tree is removed part-way through the flash, and a Sound parented to it is destroyed with it -
	-- which is what cut the destruction audio off mid-clip. The holder outlives the tree.
	local SoundHost = nil
	if Centre then
		SoundHost = Instance.new("Part")
		SoundHost.Name = "_MegaTreeAudio"
		SoundHost.Anchored = true
		SoundHost.CanCollide = false
		SoundHost.CanQuery = false
		SoundHost.CanTouch = false
		SoundHost.Transparency = 1
		SoundHost.Size = Vector3.one
		SoundHost.CFrame = CFrame.new(Centre)
		SoundHost.Parent = workspace
		Debris:AddItem(SoundHost, 12)
	else
		SoundHost = GetRoot()
	end

	-- Every destruction layer at once. Config order is the order they start, though they all begin on
	-- the same frame so it only matters for readability.
	for _, Name in ipairs(MegaTreeConfig.DestroySoundNames or {}) do
		PlaySound(Name, SoundHost)
	end

	if Centre and Size then
		PlayDestroyVfx(Centre, Size)
	end
	ShakeCamera(MegaTreeConfig.DestroyShakeStuds, MegaTreeConfig.DestroyShakeSeconds)

	-- The bar stays up into the flash rather than vanishing the instant the last hit lands.
	HideBar(tonumber(MegaTreeConfig.BarLingerSeconds) or 1.5)

	-- The explosion gets a beat to read before the tree is taken away. This used to be the lead-in to
	-- the white flash; with the flash gone it is the beat that lets the burst register first, and it is
	-- also what covers the tree vanishing - the VFX is at full tilt across these frames.
	local Lead = math.max(0, tonumber(MegaTreeConfig.FlashLeadSeconds) or 0.55)

	-- Captured before the tree is removed, as a fallback origin if the character has gone.
	local BaseCentre = nil
	if Centre and Size then
		BaseCentre = Vector3.new(Centre.X, Centre.Y - (Size.Y / 2), Centre.Z)
	end

	-- Whatever wash plays, the tree is hidden at its WHITEST point so it is never seen disappearing.
	-- That contract does not change; only who owns the wash does.
	local function HideTreeNow()
		if Tree then
			-- HIDDEN, not removed: MEGA_TRUNK is a child of this model and carries the countdown.
			SetTreeShown(Tree, false)
			if RespawnAt then
				RunCountdown(Biome, RespawnAt)
			end
		end
	end

	-- ============================================================================================
	-- THE FIRST KILL GOES TO THE VOID.
	--
	-- Only the first. The tree regrows every RespawnSeconds - thirty minutes - and a locked
	-- twenty-four second cutscene on every kill would turn a farmable boss into a toll booth. The
	-- gate costs nothing: FirstKill has been on this remote since MegaTreeService was written and was
	-- simply never read (the handler named it `_FirstKill` and threw it away).
	--
	-- The cutscene plays the wash ITSELF rather than taking over from this one, so there is no seam
	-- between two whites to get wrong - and it hides the tree at its own peak through OnWhite.
	--
	-- Play REFUSES if the cutscene is disabled or the character has gone. A Mega Tree that falls with
	-- no wash at all is worse than no cutscene, so the plain flash is the FALLBACK, not the
	-- alternative - and the reward beats are scheduled off whichever one actually ran.
	-- ============================================================================================
	local function ScheduleRewards(AfterSeconds, SkipSeedPop)
		-- "YOU UNLOCKED THE <BIOME> EGG" (v3.9.409) [Marc: "after you beat the cutscene the toast should say
		-- like you unlocked the egg for that biome"]. FIRST KILL ONLY - that is the kill that opens the egg;
		-- the tree regrows every half hour and the egg is already open after that. Timed from AfterSeconds
		-- (the cutscene's END when there was one), a beat after the seed's loot banner rises.
		local Egg = FirstKill and EggUnlockedBy(Biome)
		if Egg then
			task.delay(AfterSeconds + (tonumber(MegaTreeConfig.EggToastDelay) or 2.5), function()
				local Name = Egg.DisplayName or (tostring(Egg.Biome) .. " Egg")
				local Message = string.format(MegaTreeConfig.EggToastMessage or "You unlocked the %s! Hatch it at the Animal Farm.", Name)
				pcall(function()
					ToastsService:SpawnNotification(Message, tonumber(MegaTreeConfig.EggToastSeconds) or 5,
						MegaTreeConfig.EggToastColor or Color3.fromRGB(255, 200, 60), LocalPlayer)
				end)
			end)
		end

		-- Fireworks AFTER the wash has cleared, or they would be washed out by it.
		task.delay(AfterSeconds + (tonumber(MegaTreeConfig.FireworkDelayAfterFlash) or 0.1), function()
			-- Launched around the PLAYER, not the tree. By the time these fire the tree is gone, and a
			-- burst centred on empty ground reads as unrelated to anything the player just did.
			--
			-- Resolved INSIDE the delay, not captured when it was scheduled. After a cutscene that is
			-- twenty-four seconds later and the player has been moved twice - the position that
			-- matters is where they are standing when the fireworks actually go off.
			local Origin = nil
			if MegaTreeConfig.FireworkAroundPlayer ~= false then
				local Root = GetRoot()
				Origin = Root and Root.Position
			end
			if not Origin then
				Origin = BaseCentre
			end
			if not Origin then
				return
			end

			FireworkEffect.Play(Origin, {
				AssetFolder = MegaTreeConfig.FireworkAssetFolder,
				AssetName = MegaTreeConfig.FireworkAssetName,
				StartHeight = MegaTreeConfig.FireworkStartHeight,
				LaunchStuds = MegaTreeConfig.FireworkLaunchStuds,
				LaunchSeconds = MegaTreeConfig.FireworkLaunchSeconds,
				BurstSeconds = MegaTreeConfig.FireworkBurstSeconds,
				FlySeconds = MegaTreeConfig.FireworkFlySeconds,
				Count = MegaTreeConfig.FireworkCount,
				SpreadStuds = MegaTreeConfig.FireworkSpreadStuds,
				StaggerSeconds = MegaTreeConfig.FireworkStaggerSeconds,
				HeightVariance = MegaTreeConfig.FireworkHeightVariance,
			})
		end)

		-- The seed, arcing out of the stump and into the player. Purely cosmetic: the server granted it
		-- on the kill already, so a missed pop costs the player nothing.
		local SeedName = (BiomeConfig.MegaTreeSeeds or {})[Biome]
		local SeedEntry = SeedName and ItemCatalog.Items[SeedName]
		-- THE LOOT BANNER (v3.9.289), for biomes listed in BiomeConfig.MegaTreeSeedLootBanner. The same
		-- RewardsController.ShowLoot every other reward in the game uses, so the seed reads as loot rather
		-- than only as a toast. EVERY kill, like the seed itself - each one pays it. Shown on the CLIENT
		-- from what the server already granted (BiomeConfig.MegaTreeSeeds / MegaTreeSeedCount, the values
		-- MegaTreeService pays from), the way the meteor and group chest banners are.
		--
		-- Scheduled from AfterSeconds, which after a cutscene is measured from its END - so the banner
		-- never rises while the HUD is still hidden.
		local BannerTitle = (BiomeConfig.MegaTreeSeedLootBanner or {})[Biome]
		if BannerTitle and SeedEntry then
			local Count = math.max(1, math.floor(tonumber(BiomeConfig.MegaTreeSeedCount) or 1))
			task.delay(AfterSeconds + (tonumber(BiomeConfig.MegaTreeSeedLootDelay) or 0.8), function()
				pcall(RewardsController.ShowLoot,
					{ { Type = "Item", Name = SeedName, Amount = Count } },
					type(BannerTitle) == "string" and BannerTitle or nil,
					tonumber(BiomeConfig.MegaTreeSeedLootSeconds) or 5
				)
			end)
		end

		-- SkipSeedPop: the Mega Mushroom's scene already put the seed in the player's hands.
		if not SkipSeedPop and SeedEntry and SeedEntry.Image and SeedEntry.Image ~= "" and BaseCentre then
			local Count = math.max(1, math.floor(tonumber(BiomeConfig.MegaTreeSeedCount) or 1))
			local From = BaseCentre + Vector3.new(0, tonumber(MegaTreeConfig.SeedPopHeight) or 6, 0)

			task.delay(AfterSeconds + (tonumber(MegaTreeConfig.SeedPopDelayAfterFlash) or 0.15), function()
				pcall(MaterialPopEffect.PlayImage, From, SeedEntry.Image, Count, false)
			end)
		end
	end

	task.delay(Lead, function()
		-- BiomeConfig.MegaTreeNoCutscene opts a biome out (the Mega Mushroom); it then takes the normal
		-- repeat-kill path below even on its first kill.
		local CutsceneAllowed = not (BiomeConfig.MegaTreeNoCutscene or {})[Biome]
		local CutsceneKind = (BiomeConfig.MegaTreeCutscenes or {})[Biome]

		-- THE MEGA MUSHROOM'S OWN SCENE (v3.9.283). It hides the tree inside its spore burst and calls
		-- OnFinished from its single Stop, however it ended - so the fireworks greet the player the
		-- moment they have control back, after a skip as much as after the full scene.
		--
		-- PROTECTED (v3.9.315). A first kill in the LIVE game played no scene, no hide and no fireworks -
		-- only the server's rewards - which is what an ERROR inside Play does: it kills this delayed thread
		-- before the fallback below can run. A scene that throws now falls through to the normal kill
		-- (tree hidden, fireworks), and the error is written to the client log for diagnosis.
		local function TryScene(Scene, Options)
			local Ok, Started = pcall(Scene.Play, Biome, Options)
			if not Ok then
				warn("[MegaTree] " .. tostring(Biome) .. " first-kill cutscene errored, using the normal kill: " .. tostring(Started))
				return false
			end
			return Started == true
		end

		if FirstKill and CutsceneAllowed and CutsceneKind == "Mushroom" and TryScene(MushroomCutscene, {
			OnHide = HideTreeNow,
			OnFinished = function(SeedShown)
				ScheduleRewards(0, SeedShown)
			end,
		}) then
			return
		end

		if FirstKill and CutsceneAllowed and CutsceneKind == nil and TryScene(MegaTreeCutscene, { OnWhite = HideTreeNow }) then
			-- Measured from the END of the cutscene, so the fireworks greet a player who is back on
			-- their island rather than going off behind a white void they cannot see out of.
			ScheduleRewards(
				(tonumber(MegaTreeCutsceneConfig.EnterFadeInSeconds) or 1.5)
					+ (tonumber(MegaTreeCutsceneConfig.EnterHoldSeconds) or 0.75)
					+ (tonumber(MegaTreeCutsceneConfig.ExitAt) or 19.5)
					+ (tonumber(MegaTreeCutsceneConfig.ExitFadeInSeconds) or 2)
					+ (tonumber(MegaTreeCutsceneConfig.ExitHoldSeconds) or 0.4)
					+ (tonumber(MegaTreeCutsceneConfig.ExitFadeOutSeconds) or 1.6)
			)
			return
		end

		-- NO WASH ON A REPEAT KILL. The tree is hidden outright under the still-firing destruction VFX
		-- and the camera shake, which is what sells it now that there is no white to hide it in.
		HideTreeNow()

		-- Straight away rather than after the wash: the delay existed so the fireworks were not washed
		-- out by a white screen that no longer happens. Their own FireworkDelayAfterFlash beat still
		-- applies inside ScheduleRewards, so they follow the explosion rather than landing on top of it.
		ScheduleRewards(0)
	end)
end

-- The tree growing back.
--
-- Scaled up from almost nothing on a Back ease so it overshoots and settles, which reads as SPRINGING
-- out of the stump rather than simply appearing.
--
-- Scaled about the BASE of the bounding box, not the pivot: this tree's pivot sits mid-canopy, so
-- scaling around it would sink the trunk into the ground on the way up.
local function OnRespawned(Biome, Silent)
	-- Stops the countdown loop whatever state it was in.
	CountdownTokens[Biome] = (CountdownTokens[Biome] or 0) + 1

	-- FORGOTTEN BEFORE THE TREE IS RESOLVED, not after.
	--
	-- Known is what GetTreeInRange consults to decide whether a tree is still worth swinging at, so it
	-- has to be dropped even when there is no instance here to animate. This used to sit below the early
	-- return, which was fine for a regrow - the tree is always present for one of those - but not for
	-- /reset-data, where the island is mid-rebuild and the Mega Tree tile is not even owned yet. The
	-- stale full-hits entry then survived the reset and the client silently refused to swing at the tree
	-- it eventually expanded back to.
	Known[Biome] = nil

	local Tree = FindTree(Biome)
	if not Tree then
		return
	end

	-- Cracks cleared, or the new tree would arrive already damaged. Again after it is SHOWN, below
	-- (v3.9.453): showing it must never be the last word on the cracks.
	local ClearCracks = function()
		ApplyDamage(Tree, 0, math.max(1, tonumber(MegaTreeConfig.TotalHits) or 20))
	end
	ClearCracks()

	-- SILENT is the /reset-data path, and mirrors the flag OnDestroyed already takes for the join path.
	-- A regrow is an EVENT the player stands and watches; a reset is bookkeeping, and the springing
	-- animation with its sound, camera shake and dirt burst would play over an island being torn down.
	-- The tree is usually gone by the time this arrives - the tiles are destroyed before the reset
	-- fires - so this really guards the frame where replication has not caught up, and makes the
	-- outcome defined instead of a race.
	if Silent then
		SetTreeShown(Tree, true)
		ClearCracks()
		return
	end

	local Ok, Frame, Size = pcall(function()
		return Tree:GetBoundingBox()
	end)
	if not Ok or not Frame then
		SetTreeShown(Tree, true)
		ClearCracks()
		return
	end

	local Base = Vector3.new(Frame.Position.X, Frame.Position.Y - (Size.Y / 2), Frame.Position.Z)
	local Home = Tree:GetPivot()

	SetTreeShown(Tree, true)
	ClearCracks()

	local Seconds = math.max(0.2, tonumber(MegaTreeConfig.RegrowSeconds) or 1.6)
	local From = math.clamp(tonumber(MegaTreeConfig.RegrowStartScale) or 0.04, 0.01, 1)

	-- Sound and dirt at the base, so the burst reads as it pushing up through the ground.
	local Trunk = GetTrunk(Tree)
	PlaySound(MegaTreeConfig.RegrowSoundName, Trunk)
	ShakeCamera(MegaTreeConfig.RegrowShakeStuds, MegaTreeConfig.RegrowShakeSeconds)

	local VfxNames = MegaTreeConfig.RegrowVfxNames
	if VfxNames and #VfxNames > 0 then
		-- Reuses the destruction burst with its own asset list and a shorter life.
		local Saved = MegaTreeConfig.DestroyVfxNames
		MegaTreeConfig.DestroyVfxNames = VfxNames
		pcall(PlayDestroyVfx, Vector3.new(Base.X, Base.Y + (Size.Y * 0.15), Base.Z), Size * 0.4)
		MegaTreeConfig.DestroyVfxNames = Saved
	end

	-- Driven off a value rather than PivotTo directly, so it is one tween rather than a stepped loop -
	-- the same reason the hit wobble was rewritten in v3.6.51.
	local Driver = Instance.new("NumberValue")
	Driver.Value = From
	Driver.Parent = Tree

	local function Apply()
		local Scale = math.max(0.01, Driver.Value)
		-- Rebuilt from HOME every frame, never from the current pose, so rounding cannot accumulate.
		local Offset = Home.Position - Base
		Tree:PivotTo(CFrame.new(Base + (Offset * Scale)) * (Home - Home.Position))

		for _, Descendant in ipairs(Tree:GetDescendants()) do
			if Descendant:IsA("BasePart") then
				if Descendant:GetAttribute("AuthoredSize") == nil then
					Descendant:SetAttribute("AuthoredSize", Descendant.Size)
				end
				local Authored = Descendant:GetAttribute("AuthoredSize")
				if typeof(Authored) == "Vector3" then
					Descendant.Size = Authored * Scale
				end
			end
		end
	end

	local Connection = Driver:GetPropertyChangedSignal("Value"):Connect(Apply)
	Apply()

	TweenService:Create(
		Driver,
		TweenInfo.new(Seconds, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Value = 1 }
	):Play()

	task.delay(Seconds + 0.2, function()
		Connection:Disconnect()
		if Driver.Parent then
			Driver:Destroy()
		end
		-- Snapped exactly home, so a tween that landed at 0.9999 cannot leave the tree a hair small.
		if Tree.Parent then
			for _, Descendant in ipairs(Tree:GetDescendants()) do
				if Descendant:IsA("BasePart") then
					local Authored = Descendant:GetAttribute("AuthoredSize")
					if typeof(Authored) == "Vector3" then
						Descendant.Size = Authored
					end
				end
			end
			Tree:PivotTo(Home)
		end
	end)
end

local function TryHit()
	-- Nothing is swung at from inside the cutscene. The range checks would refuse anyway with the
	-- character 6000 studs up, but relying on that would make a locked cutscene depend on an accident
	-- of geometry rather than on being locked.
	if MegaTreeCutscene.IsPlaying() or MushroomCutscene.IsPlaying() then
		return
	end

	local Tree, Biome = GetTreeInRange()
	if not Tree or not RequestHitRemote then
		return
	end

	-- Matched to the SWING cadence, not to the server's gate. One swing, one hit. The server allows a
	-- shorter interval than this, and that gap absorbs network jitter.
	local Now = os.clock()
	if Now - LastRequestClock < (tonumber(MegaTreeConfig.HitRequestSeconds) or 0.45) then
		return
	end
	LastRequestClock = Now

	RequestHitRemote:FireServer(Biome)
end

local function OnPressed(_, WasGameProcessed)
	if WasGameProcessed then
		return
	end
	IsHolding = true
	TryHit()
end

local function OnReleased()
	IsHolding = false
end

function MegaTreeController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if MegaTreeConfig.Enabled == false then
		return
	end

	HideBarOnJoin()

	-- THE SAFETY NET UNDER THE EVENT HOOKS ABOVE.
	--
	-- ApplyDownState hooks each tree instance the first time it sees it, but something has to see it
	-- the first time - and the tree may not exist yet at startup, may be granted later by
	-- /expand-island, and is replaced outright by every stream-in. Polled rather than chased through
	-- every one of those paths, for the same reason MegaTreeService polls the respawn stamp: a timer
	-- or a hook that has to be attached in the right order is a timer that eventually is not.
	-- The work is one attribute read per biome unless something is actually wrong.
	task.spawn(function()
		while true do
			for Biome in pairs(BiomeConfig.MegaTreePlots or {}) do
				pcall(ApplyDownState, Biome)
			end
			task.wait(0.5)
		end
	end)

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Folder = Communication:WaitForChild("GAME"):WaitForChild("MegaTree")
		RequestHitRemote = Folder:WaitForChild("RequestHit")

		Folder:WaitForChild("State").OnClientEvent:Connect(function(Biome, Hits, Total)
			Known[Biome] = { Hits = Hits, Total = Total }

			local Tree = FindTree(Biome)
			if not Tree then
				return
			end

			ApplyDamage(Tree, Hits, Total)
			SetBar(Biome, Hits, Total)

			-- Everything below scales with damage, so the last hits land far harder than the first.
			local Scale = Escalation(Hits, Total)
			local Trunk = GetTrunk(Tree)

			-- Pitch climbs across the fight. This is the clearest progress cue there is - you can hear
			-- how close the tree is without looking at the bar.
			local Fraction = math.clamp(Hits / math.max(1, Total), 0, 1)
			local PitchFrom = tonumber(MegaTreeConfig.HitPitchStart) or 0.92
			local PitchTo = tonumber(MegaTreeConfig.HitPitchEnd) or 1.18
			local Pitch = PitchFrom + (PitchTo - PitchFrom) * Fraction

			PlaySound(MegaTreeConfig.HitSoundName, Trunk, MegaTreeConfig.HitSoundPitchVariance, Pitch)

			-- Every hit reveals a crack now, so the crackle plays every time rather than every other.
			PlaySound(MegaTreeConfig.StageSoundName, Trunk, nil, Pitch)

			ShakeCamera(
				(tonumber(MegaTreeConfig.HitShakeStuds) or 0.3) * Scale,
				MegaTreeConfig.HitShakeSeconds
			)

			local Root = GetRoot()
			if Root then
				WobbleTree(Tree, Root.Position, Scale)
				PlayHitVfx(Tree, Root.Position, Scale)
			end
		end)

		-- FirstKill was carried by this remote from the day MegaTreeService was written and thrown
		-- away here for just as long. It is what gates the void cutscene.
		Folder:WaitForChild("Destroyed").OnClientEvent:Connect(function(Biome, FirstKill, RespawnAt, Silent)
			OnDestroyed(Biome, RespawnAt, Silent, FirstKill)
		end)

		Folder:WaitForChild("Respawned").OnClientEvent:Connect(function(Biome, Silent)
			OnRespawned(Biome, Silent)
		end)

		-- ButtonR2 alongside mouse and touch, which is the same swing input a normal tree takes
		-- through InputService. Without it the boss was simply unbeatable on a controller: every
		-- other interaction in the game reaches console through the virtual cursor or a prompt, but
		-- the Mega Tree is hit by holding the fire input, and nothing was listening for it.
		local function IsSwingInput(Input)
			if Input.UserInputType == Enum.UserInputType.MouseButton1
				or Input.UserInputType == Enum.UserInputType.Touch
			then
				return true
			end

			return Input.UserInputType == Enum.UserInputType.Gamepad1
				and Input.KeyCode == Enum.KeyCode.ButtonR2
		end

		UserInputService.InputBegan:Connect(function(Input, WasGameProcessed)
			if IsSwingInput(Input) then
				OnPressed(Input, WasGameProcessed)
			end
		end)

		UserInputService.InputEnded:Connect(function(Input)
			if IsSwingInput(Input) then
				OnReleased()
			end
		end)

		-- Holding keeps swinging, the same as a normal tree.
		RunService.Heartbeat:Connect(function()
			if IsHolding then
				TryHit()
			end

			-- The bar hides itself once you walk away, or after the kill's linger.
			if Bar and Bar.Visible then
				if BarHideClock > 0 and os.clock() >= BarHideClock then
					Bar.Visible = false
					BarHideClock = 0
				elseif BarHideClock == 0 then
					local Tree = GetTreeInRange()
					if not Tree then
						-- Out of range: measured against the wider show range, so the bar does not
						-- flicker at the edge of chop range.
						local Root = GetRoot()
						local Near = false
						if Root then
							for Biome in pairs(BiomeConfig.MegaTreePlots or {}) do
								local Candidate = FindTree(Biome)
								if Candidate then
									local Ok, Position = pcall(function()
										return Candidate:GetPivot().Position
									end)
									if Ok and (Root.Position - Position).Magnitude <= (tonumber(MegaTreeConfig.BarShowRange) or 60) then
										Near = true
										break
									end
								end
							end
						end
						if not Near then
							Bar.Visible = false
						end
					end
				end
			end
		end)
	end)
end

return MegaTreeController
