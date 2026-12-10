-- MegaTreeCutscene.luau
-- The white void you fall into the first time you fell a biome's Mega Tree.
--
-- You drift weightlessly in an endless white, pieces of your own island tumbling past. A fairy
-- resolves out of the white a long way off and takes twelve seconds to reach you. You turn to it, you
-- touch it, and the white takes the screen again - and THAT is the fade that puts you back on your
-- island. Fortnite's butterfly, in Timberlike's vocabulary.
--
-- ENTIRELY CLIENT SIDE. Nothing here is replicated, requested or saved. The void folder is created on
-- the client, so it exists in nobody else's game; the lighting is per-client already; the animations
-- play on the local character, which is the one case Roblox replicates for free.
--
-- IT OWNS ITS OWN WHITE. On a first kill this REPLACES MegaTreeController's flash rather than
-- handing off from it: same wash, same timings, tree still hidden at the peak. Two modules agreeing
-- on what "full white" means and when it happens is a seam waiting to show; one owner has no seam.
--
-- ============================================================================================
-- TEARDOWN IS THE ONLY PART THAT CAN HURT ANYONE.
--
-- For twenty-four seconds the player is 6000 studs in the air, anchored, with no HUD, no controls
-- and a camera they do not own. If Stop() does not run, they are stuck there forever and the only
-- fix is rejoining. So it is called from FIVE places, and it is idempotent so all five may fire:
--
--   1. the normal end of the sequence
--   2. a MaxSeconds timeout, in case the sequence stalled rather than threw
--   3. LocalPlayer.CharacterAdded  - they respawned mid-cutscene
--   4. Humanoid.Died               - something killed them mid-cutscene
--   5. the pcall around the run body - the sequence threw
--
-- Every step inside Stop() is independently guarded. One failing restore must not skip the rest:
-- coming back with the wrong field of view is a blemish, coming back anchored is a bricked save.
-- ============================================================================================
--
-- API:
--   MegaTreeCutscene.Play(Biome, Options?) -> boolean Started
--   MegaTreeCutscene.IsPlaying() -> boolean
--   MegaTreeCutscene.Stop()
--
-- Options:
--   OnWhite  called at the peak of the entry wash, before the void is built. MegaTreeController
--            passes the tree-hiding it used to do inside its own flash.
--
-- Play returns FALSE if it refuses (disabled, no character, already running). The caller must have a
-- fallback: a Mega Tree that falls with no flash at all because the cutscene declined is worse than
-- no cutscene.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local StarterGui = game:GetService("StarterGui")
local Lighting = game:GetService("Lighting")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local GameFolder = script.Parent.Parent
local Shared = ReplicatedStorage:WaitForChild("Shared")

local Config = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MegaTreeCutsceneConfig"))
local AnimationTrackCache = require(Shared:WaitForChild("RIVET"):WaitForChild("Animation"):WaitForChild("AnimationTrackCache"))
local ScreenFade = require(script.Parent:WaitForChild("ScreenFade"))
local AudioBlackout = require(script.Parent:WaitForChild("AudioBlackout"))
local LighthouseController = require(GameFolder:WaitForChild("World"):WaitForChild("LighthouseController"))
local TransitionController = require(GameFolder:WaitForChild("UX"):WaitForChild("TransitionController"))

local MegaTreeCutscene = {}

local LocalPlayer = Players.LocalPlayer

-- Live state. RunToken rises on every start AND every stop, so a delayed callback from a previous
-- run can tell it is stale and do nothing - the same guard RunCountdown uses for the stump timer.
local Running = false
local RunToken = 0
local Saved = nil
local VoidFolder = nil
local RenderConnection = nil
-- BindToRenderStep is keyed by NAME, not by a connection object, so the name has to be a constant
-- both Play and Stop can reach.
local RenderBindName = "MegaTreeCutsceneStep"
local RenderBound = false
local Watchers = {}
local HoverTrack = nil
local TouchTrack = nil
-- Held so the exit can stop them EMITTING a beat before the folder is destroyed, letting the last
-- particles fade out over their own lifetime instead of popping out of existence with their parent.
local AmbientEmitters = {}
-- nil unless the world is currently silenced. Stop() reads this to know whether it owes a release.
local BlackoutToken = nil

-- ---------------------------------------------------------------------------------------------
-- Small helpers
-- ---------------------------------------------------------------------------------------------

local function GetCharacter()
	local Character = LocalPlayer.Character
	if not Character then
		return nil, nil, nil, nil
	end

	local Humanoid = Character:FindFirstChildOfClass("Humanoid")
	local Root = Character:FindFirstChild("HumanoidRootPart")
	local Animator = Humanoid and Humanoid:FindFirstChildOfClass("Animator")
	return Character, Humanoid, Root, Animator
end

-- Resizes a Model or a BasePart so its LARGEST dimension is TargetStuds, and returns nothing.
--
-- ============================================================================================
-- Model:ScaleTo IS ABSOLUTE AGAINST THE AUTHORED SCALE, NOT A MULTIPLIER ON THE CURRENT SIZE.
--
-- This is the single nastiest thing in this file. The fairy rig is authored at GetScale() = 0.0267,
-- so ScaleTo(5) does not mean "five times bigger" - it means 5 / 0.0267, or 187 times bigger. The
-- 0.93 stud fairy came out 174 studs across and filled the whole frame from 124 studs away.
--
-- Multiplying by the CURRENT scale is what makes it mean what it looks like it means, and it works
-- whatever an asset happens to be authored at. Nothing here may call ScaleTo with a bare ratio.
-- ============================================================================================
local function ResizeTo(Thing, TargetStuds)
	local Target = math.max(0.05, tonumber(TargetStuds) or 1)

	if Thing:IsA("Model") then
		local Ok, _, Extents = pcall(function()
			return Thing:GetBoundingBox()
		end)
		if not Ok or not Extents then
			return
		end

		local Largest = math.max(Extents.X, Extents.Y, Extents.Z)
		if Largest < 0.001 then
			return
		end

		pcall(function()
			Thing:ScaleTo(Thing:GetScale() * (Target / Largest))
		end)
		return
	end

	local Largest = math.max(Thing.Size.X, Thing.Size.Y, Thing.Size.Z)
	if Largest > 0.001 then
		Thing.Size = Thing.Size * (Target / Largest)
	end
end

local function GetGameAssets()
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	return Assets and Assets:FindFirstChild("GAME")
end

local function CloneSfx(Name)
	if not Name or Name == "" then
		return nil
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(Name, true)
	if not Template or not Template:IsA("Sound") then
		warn(string.format("[MegaTreeCutscene] sound %q not found in SoundService.SFX", tostring(Name)))
		return nil
	end

	return Template:Clone()
end

-- Plays a cutscene sound GLOBALLY, parented to SoundService rather than to a part.
--
-- This is the deliberate INVERSE of MegaTreeController.PlaySound, which parents to a part so the
-- boss has falloff. There is nothing in the void to have distance from - a positional sound here
-- would fade as the camera drifts, for no reason the player could ever perceive as intentional.
--
-- The fairy is the one exception, and it has its own distance for exactly that reason.

-- WHAT THE BLACKOUT MUST NOT SILENCE.
--
-- Everything under SoundService and Workspace is fair game for AudioBlackout's DescendantAdded hook,
-- INCLUDING a clone this file parented there a frame ago. Without this the cutscene mutes itself.
--
-- THE TEST IS THE NAME, NOT THE ANCESTRY, and that is not a style preference - an ancestry test is
-- actually WRONG here.
--
-- Roblox fires DescendantAdded DEFERRED: the handler runs at the next resumption point, not at the
-- moment of the reparent. The fairy is built into VoidFolder and then immediately pulled back out
-- again (it waits unparented until its beat), so by the time the blackout's handler ran,
-- IsDescendantOf(VoidFolder) answered about a moment that had already passed and came back false.
-- Measured: the fairy's own voice was muted for the entire cutscene, at volume 0.000, while every
-- other cutscene sound survived.
--
-- A name prefix cannot go stale between the event and the handler, so everything this file plays
-- carries one. The VoidFolder check is kept only as a second net for props that are never detached.
local function IsCutsceneSound(Sound)
	if string.sub(Sound.Name, 1, 9) == "_Cutscene" then
		return true
	end
	return VoidFolder ~= nil and Sound:IsDescendantOf(VoidFolder)
end

-- HANDS EMPTY IN THE VOID.
--
-- Two separate things have to happen here and neither is optional.
--
-- THE TOOL ITSELF is parented to the character BY THE SERVER so that every player can see it, which
-- means it replicates and rides along into the void: an axe floating in a white room the player is
-- supposed to be drifting through alone. There is no client-side way to take it off; it has to go
-- back through the same EquipTool remote ToolEquipController uses.
--
-- THE TOOL'S IDLE ANIMATION OUTRANKS THE DRIFT, and this is the half that is easy to miss.
-- ToolAnimator holds the held-tool idle at Action priority while the hover here is Core, so a player
-- who felled the tree with the axe in hand spent the entire cutscene standing in an axe idle instead
-- of adrift. Unequipping the tool does not stop that track by itself.
--
-- FIRED AT THE WHITE PEAK, the same contract the tree is hidden under, so the axe is never seen
-- leaving their hand.
--
-- NOTHING RESTORES IT, on purpose. ToolEquipController re-arms by proximity, and its verify pass
-- already handles "asked for this tool and it is not on the character" - so walking away from the
-- stump and back is all it takes, and there is no restore path here to get out of step.
local function UnequipTools()
	if Config.UnequipTools == false then
		return
	end

	pcall(function()
		local Communication = ReplicatedStorage:FindFirstChild("Communication")
		local Game = Communication and Communication:FindFirstChild("GAME")
		local Resources = Game and Game:FindFirstChild("Resources")
		local Remote = Resources and Resources:FindFirstChild("EquipTool")
		if Remote then
			-- nil is the unequip request. ResourceNodeService.EquipTool takes that branch first.
			Remote:FireServer(nil)
		end
	end)

	-- Resolved lazily rather than required at the top of the file: this is the only line in the whole
	-- cutscene that needs it, and a load-time require would couple Effects to Resources for one call.
	pcall(function()
		local ResourcesFolder = script.Parent.Parent:FindFirstChild("Resources")
		local Animator = ResourcesFolder and ResourcesFolder:FindFirstChild("ToolAnimator")
		if Animator then
			require(Animator).SetHeldTool(nil)
		end
	end)
end

local function PlayGlobalSound(Name, Volume, Pitch)
	local Sound = CloneSfx(Name)
	if not Sound then
		return
	end

	if Volume then
		Sound.Volume = Volume
	end
	if Pitch then
		Sound.PlaybackSpeed = Pitch
	end

	-- The prefix is what IsCutsceneSound above matches on. Not cosmetic: without it the blackout
	-- silences this the instant it is parented.
	Sound.Name = "_Cutscene" .. Sound.Name
	Sound.Parent = SoundService
	Sound:Play()
	-- Divided by the playback speed: a sound slowed to a third lasts three times as long, and Debris
	-- would otherwise cut it off two thirds of the way through.
	Debris:AddItem(Sound, math.max(Sound.TimeLength / math.max(0.05, Sound.PlaybackSpeed), 6))
end

-- ---------------------------------------------------------------------------------------------
-- Ambience
--
-- The game DOES have music now: SoundService.Playlists.Music, run by RIVET's PlaylistController,
-- shuffled so every track plays once before any repeats. This comment used to say the opposite and
-- was the reason the cutscene carried its own ambience at all.
--
-- The cutscene still carries its own bed, and should: it forces the playlist off for its duration, so
-- the void would otherwise be silent - two one-shots across twenty-odd seconds - and silence is much
-- louder in a white room with nothing in it.
--
-- IT USED TO BE A UI CHIME SLOWED TO A THIRD SPEED, standing in for a pad that did not exist in this
-- place. It is now a real ambient track, so the pitch-stretch is gone: slowing real audio down does
-- not make it atmospheric, it makes it sound broken. The layer of randomly pitched stings that used
-- to fire over the top went with it - that was texture the fake bed did not have, and the real one
-- does.
-- ---------------------------------------------------------------------------------------------

-- Tracked, because a LOOPED sound is the one thing in this file that can outlive the cutscene. The
-- one-shots clean themselves up through Debris; this list is what Stop() has to empty.
local AmbienceSounds = {}

local function StopAmbience()
	for _, Sound in ipairs(AmbienceSounds) do
		pcall(function()
			Sound:Destroy()
		end)
	end
	table.clear(AmbienceSounds)

	-- AND ANY ONE-SHOT STILL IN FLIGHT. Those are parented to SoundService and left to Debris, which
	-- is fine when the cutscene runs to completion and wrong when it does not: an exit at the wrong
	-- moment leaves a fairy sting audible over the real world with the white already gone. Matched by
	-- the same prefix everything this file plays carries.
	for _, Child in ipairs(SoundService:GetChildren()) do
		if Child:IsA("Sound") and string.sub(Child.Name, 1, 9) == "_Cutscene" then
			pcall(function()
				Child:Destroy()
			end)
		end
	end
end

local function StartAmbience()
	local Bed = CloneSfx(Config.AmbienceBedName)
	if not Bed then
		return
	end

	-- The name is load-bearing: IsCutsceneSound matches the _Cutscene prefix, and this is parented to
	-- SoundService where the blackout would otherwise find it.
	Bed.Name = "_CutsceneBed"
	Bed.Looped = true

	-- Faded UP rather than started at volume: a bed that begins at full is an event, and this is
	-- supposed to be the room rather than something happening in it.
	Bed.Volume = 0
	Bed.Parent = SoundService
	Bed:Play()

	TweenService:Create(
		Bed,
		TweenInfo.new(math.max(0.1, tonumber(Config.AmbienceBedFadeSeconds) or 2.5)),
		{ Volume = tonumber(Config.AmbienceBedVolume) or 0.55 }
	):Play()

	table.insert(AmbienceSounds, Bed)
end

-- CAN THE PLAYER SEE THIS POINT RIGHT NOW?
--
-- The gate on every debris recycle. A prop that is repositioned while it is in frame does not read as
-- recycled, it reads as DELETED - the thing you were watching drift past simply is not there any
-- more. Marc: "during the cutscene do not remove any items floating like don't delete them midscene".
--
-- Two ways to be genuinely unseeable, and the fog one matters as much as the frustum one:
--   BEYOND FogEnd it renders as flat FogColor - pure white on pure white. Read off Lighting rather
--   than from config so it always matches whatever LighthouseController.Apply("Void") actually set.
--   BEHIND OR OUTSIDE THE FRAME, with a margin. WorldToViewportPoint tests a POINT, but a prop has
--   width, so a centre just past the edge can still have half of itself on screen. The margin is
--   what stops a recycle happening in the corner of the player's eye.
local function IsHiddenFromLens(Position)
	local Camera = workspace.CurrentCamera
	if not Camera then
		-- No camera to be seen by. Never claim something is hidden on a guess: the cost of being wrong
		-- here is a prop vanishing in full view, and the cost of being over-cautious is a prop drifting
		-- a little further before it turns around.
		return false
	end

	local FogEnd = tonumber(Lighting.FogEnd)
	if FogEnd and (Position - Camera.CFrame.Position).Magnitude >= FogEnd then
		return true
	end

	local Point, OnScreen = Camera:WorldToViewportPoint(Position)
	if not OnScreen and Point.Z <= 0 then
		return true -- behind the lens
	end

	local Viewport = Camera.ViewportSize
	local MarginX = Viewport.X * 0.2
	local MarginY = Viewport.Y * 0.2

	return Point.Z <= 0
		or Point.X < -MarginX or Point.X > Viewport.X + MarginX
		or Point.Y < -MarginY or Point.Y > Viewport.Y + MarginY
end

-- A random point on the shell the debris lives on.
local function ShellPoint(Origin, Inner, Outer)
	-- Rejection-free uniform direction: a random unit vector built from two angles clusters at the
	-- poles, which would leave a visible gap around the horizon.
	local Theta = math.random() * math.pi * 2
	local Z = math.random() * 2 - 1
	local Radius = math.sqrt(math.max(0, 1 - Z * Z))
	local Direction = Vector3.new(Radius * math.cos(Theta), Z, Radius * math.sin(Theta))

	local Distance = Inner + math.random() * math.max(0.1, Outer - Inner)
	return Origin + Direction * Distance
end

-- ---------------------------------------------------------------------------------------------
-- The void
-- ---------------------------------------------------------------------------------------------

-- Where the void is built: straight up from the player's OWN island, so two players on one server
-- never share one. Falls back to the character's own position if the plot has not replicated.
local function ResolveOrigin()
	local Offset = typeof(Config.VoidOffset) == "Vector3" and Config.VoidOffset or Vector3.new(0, 6000, 0)

	local World = workspace:FindFirstChild("GAME")
	local Plots = World and World:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	local Land = Plot and Plot:FindFirstChild("Land")

	if Land then
		local Ok, Pivot = pcall(function()
			return Land:GetPivot()
		end)
		if Ok and Pivot then
			return Pivot.Position + Offset
		end
	end

	local _, _, Root = GetCharacter()
	if Root then
		return Root.Position + Offset
	end

	return Offset
end

-- Walks a dot path under Assets.GAME. Landing on a Folder picks a random child, so a path can name a
-- whole Variants folder instead of one rock.
local function ResolveAssetPath(Path)
	local Current = GetGameAssets()
	if not Current then
		return nil
	end

	for Segment in string.gmatch(tostring(Path), "[^%.]+") do
		Current = Current:FindFirstChild(Segment)
		if not Current then
			return nil
		end
	end

	if Current:IsA("Folder") then
		local Children = Current:GetChildren()
		if #Children == 0 then
			return nil
		end
		Current = Children[math.random(#Children)]
	end

	if Current:IsA("BasePart") or Current:IsA("Model") then
		return Current
	end

	return nil
end

-- Strips everything that would make a prop behave like a game object rather than like debris.
--
-- The Highlight matters most: Fruit assets carry one, and a highlight renders THROUGH fog, so an
-- apple 160 studs out would show as a hard outline floating in an otherwise empty white.
local function SanitiseProp(Instance_)
	for _, Descendant in ipairs(Instance_:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Descendant.Anchored = true
			Descendant.CanCollide = false
			Descendant.CanQuery = false
			Descendant.CanTouch = false
			Descendant.CastShadow = false
			Descendant.Massless = true
		elseif Descendant:IsA("Highlight") or Descendant:IsA("ProximityPrompt")
			or Descendant:IsA("BillboardGui") or Descendant:IsA("SurfaceGui")
			or Descendant:IsA("Sound") or Descendant:IsA("BaseScript")
		then
			Descendant:Destroy()
		end
	end

	-- Set on the clone ITSELF as well: GetDescendants does not include the instance it is called on,
	-- which is the trap PlayDestroyVfx documents for its emitter parts.
	if Instance_:IsA("BasePart") then
		Instance_.Anchored = true
		Instance_.CanCollide = false
		Instance_.CanQuery = false
		Instance_.CanTouch = false
		Instance_.CastShadow = false
		Instance_.Massless = true
	end
end

-- The white box that hides the sky.
--
-- FOG DOES NOT TOUCH THE SKYBOX. That is the whole reason this part exists. Roblox draws the sky
-- unfogged at infinite distance, so with fog alone the void was a character drifting in front of
-- DaySky's clouds and painted sea - which is what the very first capture showed.
--
-- SIX SLABS, NOT ONE BOX. The first attempt was a single 640-stud cube around the camera, and it
-- rendered nothing at all: Roblox back-face culls, so from INSIDE a solid part you see straight
-- through it. The capture showed the sky exactly as before.
--
-- Six thin slabs arranged as walls work because the camera is in the gap BETWEEN them, looking at
-- each slab's own outward face - an ordinary front face, drawn like any other. Overlapped past the
-- corners so there is no seam to catch.
--
-- Sized well BEYOND FogEnd on purpose, so every slab renders as flat FogColor. No material work, no
-- gradient, no visible corners: the fog paints them, and it is the exact same white the drifting
-- props dissolve into.
local function BuildShell(Origin)
	local Radius = math.max(20, tonumber(Config.ShellRadius) or 320)
	local Span = Radius * 2 + 40 -- overlap, so the corners cannot show a sliver of sky
	local Thickness = 4

	local Faces = {
		{ Offset = Vector3.new(Radius, 0, 0), Size = Vector3.new(Thickness, Span, Span) },
		{ Offset = Vector3.new(-Radius, 0, 0), Size = Vector3.new(Thickness, Span, Span) },
		{ Offset = Vector3.new(0, Radius, 0), Size = Vector3.new(Span, Thickness, Span) },
		{ Offset = Vector3.new(0, -Radius, 0), Size = Vector3.new(Span, Thickness, Span) },
		{ Offset = Vector3.new(0, 0, Radius), Size = Vector3.new(Span, Span, Thickness) },
		{ Offset = Vector3.new(0, 0, -Radius), Size = Vector3.new(Span, Span, Thickness) },
	}

	local Shell = Instance.new("Folder")
	Shell.Name = "_Shell"
	Shell.Parent = VoidFolder

	for Index, Face in ipairs(Faces) do
		local Wall = Instance.new("Part")
		Wall.Name = "Wall" .. Index
		Wall.Size = Face.Size
		Wall.CFrame = CFrame.new(Origin + Face.Offset)
		Wall.Anchored = true
		Wall.CanCollide = false
		Wall.CanQuery = false
		Wall.CanTouch = false
		Wall.CastShadow = false
		Wall.Massless = true
		Wall.Material = Enum.Material.SmoothPlastic
		Wall.Color = Color3.new(1, 1, 1)
		Wall.Parent = Shell
	end

	return Shell
end

local function BuildDrift(Origin)
	local Paths = Config.DriftAssetPaths or {}
	if #Paths == 0 then
		return {}
	end

	local Inner = tonumber(Config.DriftInnerRadius) or 45
	local Outer = tonumber(Config.DriftOuterRadius) or 130
	local SizeMin = tonumber(Config.DriftSizeMin) or 2.5
	local SizeMax = tonumber(Config.DriftSizeMax) or 8
	local SpeedMin = tonumber(Config.DriftSpeedMin) or 1.2
	local SpeedMax = tonumber(Config.DriftSpeedMax) or 4
	local SpinMax = tonumber(Config.DriftSpinMax) or 0.5

	local Props = {}
	local Missing = {}

	for Index = 1, math.max(0, math.floor(tonumber(Config.DriftCount) or 0)) do
		local Path = Paths[((Index - 1) % #Paths) + 1]
		local Template = ResolveAssetPath(Path)

		if not Template then
			-- Warned ONCE per path, not once per prop: a bad path would otherwise print 26 times.
			if not Missing[Path] then
				Missing[Path] = true
				warn(string.format("[MegaTreeCutscene] drift asset %q not found, skipped", tostring(Path)))
			end
			continue
		end

		local Clone = Template:Clone()
		SanitiseProp(Clone)

		-- NORMALISED TO A TARGET SIZE, not multiplied by a scale.
		--
		-- These assets were authored for completely different jobs: an apple is 2.8 studs across, a
		-- mushroom node is 46. One shared multiplier keeps them 16x apart, and an early capture was
		-- dominated by a single mushroom with everything else invisible beside it. Measuring each
		-- clone and sizing it to a target is what makes unrelated assets read as one debris field.
		ResizeTo(Clone, SizeMin + math.random() * math.max(0, SizeMax - SizeMin))

		local Position = ShellPoint(Origin, Inner, Outer)
		local Rotation = CFrame.Angles(math.random() * 6.28, math.random() * 6.28, math.random() * 6.28)
		Clone:PivotTo(CFrame.new(Position) * Rotation)
		Clone.Parent = VoidFolder

		-- Drift is a fixed velocity per prop, so they cross the shell rather than orbiting it - an
		-- orbit reads as a carousel, which is the opposite of aimless.
		local Direction = (ShellPoint(Origin, Inner, Outer) - Position)
		if Direction.Magnitude < 0.01 then
			Direction = Vector3.new(1, 0, 0)
		end

		table.insert(Props, {
			Instance = Clone,
			Position = Position,
			Rotation = Rotation,
			Velocity = Direction.Unit * (SpeedMin + math.random() * math.max(0, SpeedMax - SpeedMin)),
			Spin = Vector3.new(
				(math.random() * 2 - 1) * SpinMax,
				(math.random() * 2 - 1) * SpinMax,
				(math.random() * 2 - 1) * SpinMax
			),
		})
	end

	return Props
end

-- The fairy, with MagicOrb's glow bolted on.
--
-- The glow is added as a WHOLE CLONED PART parented into the fairy model rather than by moving
-- MagicOrb's emitters and Trail across one at a time. A Trail references two Attachments by
-- property, and re-parenting the pieces separately is how you end up with a Trail that renders
-- nothing; cloning the part keeps every one of those links intact, and Model:PivotTo carries an
-- anchored child along with everything else.
local function BuildFairy(Origin)
	local GameAssets = GetGameAssets()
	local Folder = GameAssets and GameAssets:FindFirstChild(Config.FairyFolder or "Fairy")
	local Template = Folder and Folder:FindFirstChild(Config.FairyName or "Fairy")
	if not Template then
		warn("[MegaTreeCutscene] fairy rig missing - the cutscene has no subject, refusing")
		return nil
	end

	local Fairy = Template:Clone()
	SanitiseProp(Fairy)

	-- Sized BEFORE the glow goes on, or the orb's emitters are scaled with it and the fairy arrives
	-- inside a cloud several times too big.
	ResizeTo(Fairy, tonumber(Config.FairySizeStuds) or 3)

	local Primary = Fairy.PrimaryPart or Fairy:FindFirstChildWhichIsA("BasePart", true)
	if not Primary then
		Fairy:Destroy()
		warn("[MegaTreeCutscene] fairy rig has no parts, refusing")
		return nil
	end
	Fairy.PrimaryPart = Primary

	local FxFolder = GameAssets and GameAssets:FindFirstChild(Config.GlowAssetFolder or "FX_Assets")
	local Orb = FxFolder and FxFolder:FindFirstChild(Config.GlowAssetName or "MagicOrb")
	if Orb and Orb:IsA("BasePart") then
		local Glow = Orb:Clone()
		Glow.Name = "_Glow"
		Glow.Anchored = true
		Glow.CanCollide = false
		Glow.CanQuery = false
		Glow.CanTouch = false
		Glow.CastShadow = false
		-- Invisible itself: it is a carrier for the emitters, not something to look at.
		Glow.Transparency = 1
		Glow.Size = Vector3.new(0.2, 0.2, 0.2)
		Glow.CFrame = Primary.CFrame

		-- SCALED DOWN HARD. MagicOrb is authored to read against a dark island at night; at its own
		-- size in a white void it produced a blown-out disc that swallowed a third of the screen and
		-- hid the fairy inside its own halo. White glow on white ground is not brightness, it is
		-- erasure - so the particles shrink and the fairy's violet body does the reading instead.
		local ParticleScale = math.max(0.01, tonumber(Config.GlowParticleScale) or 0.22)

		for _, Descendant in ipairs(Glow:GetDescendants()) do
			if Descendant:IsA("ParticleEmitter") then
				Descendant.Enabled = true

				local Keys = {}
				for _, Key in ipairs(Descendant.Size.Keypoints) do
					table.insert(Keys, NumberSequenceKeypoint.new(
						Key.Time,
						Key.Value * ParticleScale,
						Key.Envelope * ParticleScale
					))
				end
				pcall(function()
					Descendant.Size = NumberSequence.new(Keys)
				end)
			elseif Descendant:IsA("Trail") then
				-- The trail is WIDENED rather than shrunk. It is a thin coloured wake rather than a
				-- bloom, and it is the clearest read there is on where something is going when the
				-- background has no features to judge motion against.
				Descendant.Enabled = true
				Descendant.Lifetime = Descendant.Lifetime * (tonumber(Config.TrailLifetimeScale) or 1.7)

				local Wide = tonumber(Config.TrailWidthScale) or 2.6
				local Keys = {}
				for _, Key in ipairs(Descendant.WidthScale.Keypoints) do
					table.insert(Keys, NumberSequenceKeypoint.new(
						Key.Time,
						Key.Value * Wide,
						Key.Envelope * Wide
					))
				end
				pcall(function()
					Descendant.WidthScale = NumberSequence.new(Keys)
				end)

				-- The wake keeps the FULL tint even though the body only takes part of it. A trail is a
				-- thin smear a long way from the eye; at half strength against white it is barely there.
				if typeof(Config.FairyTintColour) == "Color3" then
					Descendant.Color = ColorSequence.new(Config.FairyTintColour)
				end
			elseif Descendant:IsA("Beam") then
				Descendant.Enabled = true
			end
		end

		Glow.Parent = Fairy
	else
		warn("[MegaTreeCutscene] MagicOrb missing - the fairy will read as a dull dot against white")
	end

	-- OFF BY DEFAULT, and the flag is not laziness. A point light in a fully lit white void adds
	-- nothing a player can see and everything a bloom pass can exaggerate. Kept behind a config flag
	-- rather than deleted so it can be tried again if the void is ever retuned darker.
	if Config.FairyLightEnabled then
		local Light = Instance.new("PointLight")
		Light.Name = "_FairyLight"
		Light.Color = typeof(Config.FairyLightColour) == "Color3" and Config.FairyLightColour or Color3.new(1, 1, 1)
		Light.Brightness = tonumber(Config.FairyLightBrightness) or 6
		Light.Range = tonumber(Config.FairyLightRange) or 26
		Light.Shadows = false
		Light.Parent = Primary
	end

	-- MAKING IT READ AGAINST WHITE, without an outline.
	--
	-- There was a Highlight here and it did work - highlights are not fogged, so it held a crisp
	-- silhouette at any distance. It drew a hard black edge, which makes a living thing look like a
	-- selected object, so it is gone. Colour and a wake were doing the real work anyway: a saturated
	-- violet is about the only thing that survives a pure white background.
	--
	-- Applied to the CLONE. The authored rig in Assets is untouched.
	-- BLENDED toward the tint, not replaced by it. A full repaint came out as flat neon magenta,
	-- which reads at any distance and also stops looking like the fairy.
	local TintStrength = math.clamp(tonumber(Config.FairyTintStrength) or 0.45, 0, 1)
	if typeof(Config.FairyTintColour) == "Color3" and TintStrength > 0 then
		for _, Descendant in ipairs(Fairy:GetDescendants()) do
			if Descendant:IsA("BasePart") then
				Descendant.Color = Descendant.Color:Lerp(Config.FairyTintColour, TintStrength)
			end
		end
	end

	-- ITS VOICE. A LOOP GETS DISTANCE; A STING DOES NOT, AND THAT IS NOT A STYLE CHOICE.
	--
	-- As a LOOP it is the one positional sound in the whole cutscene: parented to a PART so it has
	-- rolloff, which is the shape MegaTreeController.PlaySound uses and the exact inverse of
	-- PlayGlobalSound above. The fairy is the only thing here that HAS a distance, and hearing it
	-- swell before you can pick it out of the white is half the fix for "you never see it coming".
	--
	-- As a ONE-SHOT that same rolloff silences it outright. Measured: the sting fires at the spawn
	-- beat with the fairy 109 studs from the lens, against a FairySoundMaxDistance of 110 - i.e. at
	-- the far end of its own falloff curve, attenuated to nothing, every single run. The range was
	-- authored for a voice that STARTS distant and closes; a one-shot only ever plays at the moment
	-- it is furthest away. An arrival cue is an EVENT rather than a thing with a location, so it goes
	-- out flat like every other cutscene one-shot, and the rolloff keys are simply not consulted.
	if Config.FairySoundLooped ~= false then
		local Voice = CloneSfx(Config.FairySoundName)
		if Voice then
			-- PREFIXED like every other sound this file plays. It lives inside the void folder, but that
			-- is not enough on its own: see IsCutsceneSound on why an ancestry test cannot be trusted.
			Voice.Name = "_CutsceneFairyVoice"
			Voice.Looped = true
			Voice.Volume = tonumber(Config.FairySoundVolume) or 0.5
			Voice.PlaybackSpeed = tonumber(Config.FairySoundSpeed) or 1
			Voice.RollOffMinDistance = tonumber(Config.FairySoundMinDistance) or 12
			Voice.RollOffMaxDistance = tonumber(Config.FairySoundMaxDistance) or 110
			Voice.Parent = Primary
			Voice:Play()
			-- Not tracked in AmbienceSounds: it lives inside the void folder, so destroying the folder
			-- takes it with it. Only sounds parented OUTSIDE the folder can outlive the cutscene.
		end
	else
		-- Fired at the spawn beat rather than here: the fairy is built at t=0 but stays UNPARENTED
		-- until FairySpawnAt, and a sting started now would have run out before she exists.
		--
		-- Guarded on the FAIRY still being in the world, which is the same test the positional version
		-- used. If the cutscene ended early the fairy went with the void folder, and this must not fire
		-- a sound into the real game world after the white has cleared.
		task.delay(math.max(0, tonumber(Config.FairySpawnAt) or 4.5), function()
			if Fairy:IsDescendantOf(workspace) then
				PlayGlobalSound(
					Config.FairySoundName,
					tonumber(Config.FairySoundVolume) or 0.5,
					tonumber(Config.FairySoundSpeed) or 1
				)
			end
		end)
	end

	Fairy:PivotTo(CFrame.new(Origin))
	Fairy.Parent = VoidFolder

	return Fairy
end

-- THE FAIRY IS A BEE, and its wings are not rigged.
--
-- Assets.GAME.Fairy.Fairy is a body Part plus two Cute-Bee_Plane meshes. No Motor6D, no Humanoid, no
-- animation - just three anchored parts - so the flap has to be driven per frame off the body.
--
-- Measured: the wings sit at (0.143, 0.271, +/-0.244) in body space, i.e. mirrored across the body's
-- Z axis. The hinge is therefore the body's X axis, and the two wings take opposite signs so they
-- beat in mirror rather than both swinging the same way.
--
-- Rotating the OFFSET about the body origin rather than spinning each wing in place: a wing rotated
-- about its own centre just twirls, which is not a flap. The body is close enough to the wing roots
-- on a model this small for that to read as a hinge.
local function CollectWings(Fairy)
	local Body = Fairy and Fairy.PrimaryPart
	if not Body then
		return nil
	end

	local Wings = {}
	for _, Descendant in ipairs(Fairy:GetDescendants()) do
		if Descendant:IsA("BasePart") and Descendant ~= Body then
			local Offset = Body.CFrame:ToObjectSpace(Descendant.CFrame)
			table.insert(Wings, {
				Part = Descendant,
				Offset = Offset,
				-- Which side of the mirror it is on.
				Sign = Offset.Position.Z >= 0 and 1 or -1,
			})
		end
	end

	if #Wings == 0 then
		return nil
	end

	return { Body = Body, Wings = Wings, BuildScale = Fairy:GetScale() }
end

-- Applied AFTER the fairy has been pivoted for the frame, since every wing is positioned from the
-- body's current CFrame.
--
-- Offsets are scaled by how far the model has been shrunk since they were measured. The fairy draws
-- itself down from 3 studs to 1.8 across the settle, and offsets frozen at build size would leave the
-- wings floating off a body that is no longer that big.
local function DriveWings(Rig, Clock, RestScale)
	if not Rig or not Rig.Body.Parent then
		return
	end

	local Degrees = tonumber(Config.FairyWingFlapDegrees) or 34
	local Speed = tonumber(Config.FairyWingFlapSpeed) or 19
	local Amount = math.rad(Degrees) * math.sin(Clock * Speed) * RestScale

	local Scale = 1
	pcall(function()
		Scale = Rig.Body.Parent:GetScale() / math.max(0.0001, Rig.BuildScale)
	end)

	local BodyCFrame = Rig.Body.CFrame
	for _, Wing in ipairs(Rig.Wings) do
		local Offset = Wing.Offset
		Wing.Part.CFrame = BodyCFrame
			* CFrame.Angles(Amount * Wing.Sign, 0, 0)
			* (CFrame.new(Offset.Position * Scale) * (Offset - Offset.Position))
	end
end

-- MARC'S AVATAR, flying in to wave.
--
-- NOT through SanitiseProp, which is the trap here. SanitiseProp anchors EVERY part, and an R15 rig
-- with anchored limbs cannot be animated at all - Motor6Ds do not move a part that is anchored in its
-- own right. Only the HumanoidRootPart is anchored, which anchors the whole assembly through the
-- joints while leaving the limbs free for the animator.
local function BuildTblox()
	local Template = ResolveAssetPath(Config.TbloxAssetPath)
	if not Template then
		warn(string.format("[MegaTreeCutscene] %q not found, skipped", tostring(Config.TbloxAssetPath)))
		return nil
	end

	local Rig = Template:Clone()
	Rig.Name = "_CutsceneTblox"

	local Root = Rig:FindFirstChild("HumanoidRootPart")
	local Humanoid = Rig:FindFirstChildOfClass("Humanoid")
	if not Root or not Humanoid then
		warn("[MegaTreeCutscene] TbloxGuy has no HumanoidRootPart or Humanoid, skipped")
		Rig:Destroy()
		return nil
	end

	-- THE ANIMATION IDS ARE READ FIRST, BEFORE ANYTHING IS STRIPPED, and that ordering is the whole
	-- reason this is a separate step rather than a line further down.
	--
	-- The Idle and Wave Animation objects are children of the model's own NPC Script - not of the
	-- model. Destroying the script takes them with it, so looking them up afterwards returns nil and
	-- the wave silently never plays. It failed exactly that way once: no error, no warning, just a man
	-- flying in and standing there.
	local function IdOf(Name)
		local Found = Rig:FindFirstChild(Name, true)
		return Found and Found:IsA("Animation") and Found.AnimationId or nil
	end

	local IdleId = IdOf(Config.TbloxIdleAnimationName or "Idle")
	local WaveId = IdOf(Config.TbloxWaveAnimationName or "Wave")

	if not WaveId then
		warn("[MegaTreeCutscene] TbloxGuy has no Wave animation - he will fly in but not wave")
	end

	-- WHAT THE FADE HAS TO PUT BACK. Captured per object rather than assumed to be 0, because an
	-- avatar is not uniformly opaque: the HumanoidRootPart is authored at 1 and must STAY invisible,
	-- and accessories like glasses can be authored part-transparent. Fading everything to a flat 0
	-- would end the fade by making him wrong rather than by making him visible.
	--
	-- Decals and Textures carry their own Transparency and are NOT covered by the part's - the face is
	-- a Decal, so leaving them out fades the head away and leaves a face hanging in the white.
	-- Clothing needs nothing: a Shirt draws onto the part's surface, so the part's transparency takes
	-- it along.
	local Fades = {}

	for _, Descendant in ipairs(Rig:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			-- Anchored ONLY at the root. See the header.
			Descendant.Anchored = Descendant == Root
			Descendant.CanCollide = false
			Descendant.CanQuery = false
			Descendant.CanTouch = false
			Descendant.CastShadow = false
			Descendant.Massless = true
			table.insert(Fades, { Object = Descendant, Opaque = Descendant.Transparency })
		elseif Descendant:IsA("Decal") or Descendant:IsA("Texture") then
			table.insert(Fades, { Object = Descendant, Opaque = Descendant.Transparency })
		elseif Descendant:IsA("BaseScript") or Descendant:IsA("ProximityPrompt")
			or Descendant:IsA("Sound") or Descendant:IsA("Highlight")
		then
			-- The model ships with its own NPC script. Left in, it would fight every pose set here.
			Descendant:Destroy()
		end
	end

	-- No name tag, no health bar. He is scenery, not a character you can interact with.
	Humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	Humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	Humanoid.WalkSpeed = 0
	Humanoid.JumpPower = 0
	pcall(function()
		-- Same reason it is done to the player: in any other state the Humanoid's own state machine
		-- keeps driving poses and fights the animation.
		Humanoid:ChangeState(Enum.HumanoidStateType.Physics)
	end)

	local Animator = Humanoid:FindFirstChildOfClass("Animator")
	if not Animator then
		Animator = Instance.new("Animator")
		Animator.Parent = Humanoid
	end

	return {
		Model = Rig,
		Root = Root,
		Animator = Animator,
		IdleId = IdleId,
		WaveId = WaveId,
		Fades = Fades,
	}
end

-- HOW HE ARRIVES INSTEAD OF APPEARING.
--
-- He used to be parented at full opacity, which against a featureless white background reads as a man
-- switching on rather than a man flying in - there is no scenery for him to emerge from behind, so
-- the only cue available is the fade itself.
--
-- Alpha 0 is fully gone, alpha 1 is exactly as authored. Interpolating toward each object's OWN
-- opaque value rather than toward 0 is what keeps the root invisible and any authored transparency
-- intact at the end of the fade.
local function SetTbloxAlpha(Tblox, Alpha)
	if not Tblox or not Tblox.Fades then
		return
	end

	Alpha = math.clamp(Alpha, 0, 1)

	for _, Fade in ipairs(Tblox.Fades) do
		if Fade.Object.Parent then
			Fade.Object.Transparency = 1 - (1 - Fade.Opaque) * Alpha
		end
	end
end

-- Timber's headstone, tumbling through the void.
--
-- A BEAT, NOT DEBRIS, which is why it is built here rather than added to DriftAssetPaths. At the
-- pool's 2.5-to-8 studs nobody would ever read the name on it, and a headstone recycled onto the far
-- shell four times is furniture. This makes ONE slow, close, legible pass and is then gone.
--
-- Returned unparented. The caller parents it at GravestoneAt, so it is not sitting in frame for the
-- six seconds before its moment.
local function BuildGravestone()
	local Template = ResolveAssetPath(Config.GravestoneAssetPath)
	if not Template then
		warn(string.format("[MegaTreeCutscene] gravestone %q not found, skipped",
			tostring(Config.GravestoneAssetPath)))
		return nil
	end

	local Clone = Template:Clone()
	SanitiseProp(Clone)
	-- Through ResizeTo like everything else. This model is authored at GetScale() = 0.1302, so a bare
	-- ScaleTo(14) would mean 14 / 0.1302 - a seven hundred stud headstone.
	ResizeTo(Clone, tonumber(Config.GravestoneSizeStuds) or 14)

	return Clone
end

-- ---------------------------------------------------------------------------------------------
-- VFX
-- ---------------------------------------------------------------------------------------------

-- The ambient one, and it is STATIC AT THE VOID ORIGIN rather than pinned to the camera.
--
-- That reads as the wrong choice until you check the numbers. Its emitters run at Speed 0.01, so the
-- particles hang exactly where they are born, and its volume is 37 x 14 x 41 studs. PlayerDriftRadius
-- is 3.2 and the camera sits about 17 studs back, so the entire shot lives inside the box for the
-- whole run - there is no drifting out of it to solve. Pinning it to the camera would also destroy
-- the one thing world-space particles buy you here: motes that hold still are what tell you that YOU
-- are the thing moving.
--
-- Its authored rotation is preserved. The particle box does not care, but the same model carries
-- eight Beams across two parts that were aimed deliberately.
local function BuildAmbientVfx(Origin)
	local Template = ResolveAssetPath(Config.AmbientVfxAssetPath)
	if not Template or not VoidFolder then
		return
	end

	local Effect = Template:Clone()
	Effect.Name = "_CutsceneAmbientVfx"

	-- THIS IS WHAT ANCHORS THE BEAM RIG. Two of the three parts ship unanchored, and unanchored at
	-- 6000 studs up means they are somewhere else entirely by the time the reveal finishes.
	SanitiseProp(Effect)

	local Pivot = Template:GetPivot()
	Effect:PivotTo(CFrame.new(Origin) * (Pivot - Pivot.Position))

	-- THE BEAMS ARE STRIPPED. Six of them, 5 to 10 studs wide - the pale "winter light" sheets.
	--
	-- v3.8.3 pushed them out to 58 studs so they stopped smearing across the character. Marc's verdict
	-- on seeing that was that they look bad wherever they are and only the particles are wanted, so
	-- they now go entirely. Their host parts go with them if they carry nothing else - they are
	-- invisible and would just be two 32-stud colliders' worth of nothing sitting in the void.
	--
	-- Stripped from the CLONE. The asset in Assets.GAME.Cutscene is Marc's and stays intact.
	if Config.AmbientVfxBeamsEnabled ~= true then
		local Hosts = {}
		for _, Descendant in ipairs(Effect:GetDescendants()) do
			if Descendant:IsA("Beam") then
				local Host = Descendant:FindFirstAncestorWhichIsA("BasePart")
				if Host and not table.find(Hosts, Host) then
					table.insert(Hosts, Host)
				end
				Descendant:Destroy()
			end
		end

		for _, Host in ipairs(Hosts) do
			local Keep = false
			for _, Descendant in ipairs(Host:GetDescendants()) do
				if Descendant:IsA("ParticleEmitter") or Descendant:IsA("Trail") or Descendant:IsA("Light") then
					Keep = true
					break
				end
			end
			if not Keep and Host ~= Effect then
				Host:Destroy()
			end
		end
	end

	-- Leaves runs at rate 100 with a 4s lifetime and Glow at 50 with 2s - roughly 500 alive, with the
	-- camera INSIDE the volume. The asset was authored to be seen from outside, near a Mega Tree.
	local Scale = math.max(0, tonumber(Config.AmbientVfxRateScale) or 1)
	for _, Descendant in ipairs(Effect:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			Descendant.Rate = Descendant.Rate * Scale
			table.insert(AmbientEmitters, Descendant)
		end
	end

	Effect.Parent = VoidFolder
end

-- The burst on contact.
--
-- EMIT, NOT A WINDOW - and this is the one place the house pattern does not apply. Every other
-- one-shot VFX in this game is played by enabling its emitters for a fraction of a second and then
-- switching them off (FireworkEffect, ResourceNodeController, the machines). That cannot play this
-- asset: its five emitters run at rates between 1 and 10 per second, so the house 0.25s window yields
-- UNDER ONE PARTICLE. The changelog archive already flagged Emit(n) as the alternative for exactly
-- this shape of asset; this is that case.
--
-- The counts come from each emitter's own authored Rate rather than from a number picked here, so
-- retuning the asset in Studio retunes the burst without anyone touching code.
local function PlayTouchVfx(Position)
	local Template = ResolveAssetPath(Config.TouchVfxAssetPath)
	if not Template or not VoidFolder then
		return
	end

	local Effect = Template:Clone()
	Effect.Name = "_CutsceneTouchVfx"
	SanitiseProp(Effect)
	Effect:PivotTo(CFrame.new(Position))

	local Seconds = math.max(0.05, tonumber(Config.TouchVfxBurstSeconds) or 1.5)
	local Longest = 0

	for _, Descendant in ipairs(Effect:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			-- Off, because the burst is the Emit below. Left enabled it would also trickle.
			Descendant.Enabled = false
			Longest = math.max(Longest, Descendant.Lifetime.Max)
		end
	end

	Effect.Parent = VoidFolder

	-- AFTER PARENTING, deliberately: Emit on an instance outside the DataModel is discarded, which
	-- fails as a burst that silently never appears.
	for _, Descendant in ipairs(Effect:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			pcall(function()
				Descendant:Emit(math.max(1, math.ceil(Descendant.Rate * Seconds)))
			end)
		end
	end

	Debris:AddItem(Effect, Longest + 0.5)
end

-- ---------------------------------------------------------------------------------------------
-- Animation
-- ---------------------------------------------------------------------------------------------

-- Reuses RIVET's AnimationTrackCache exactly as ToolAnimator does, so tracks are cached per Animator
-- and dropped automatically when the character is replaced.
local function LoadTrack(Animator, AnimationId)
	if not Animator or not AnimationId or AnimationId == "" then
		return nil
	end

	local Animation = Instance.new("Animation")
	Animation.AnimationId = AnimationId

	local Ok, Track = pcall(function()
		return AnimationTrackCache.Get(Animator, Animation)
	end)

	if not Ok or not Track then
		warn(string.format("[MegaTreeCutscene] animation %s failed to load", tostring(AnimationId)))
		return nil
	end

	return Track
end

-- ---------------------------------------------------------------------------------------------
-- Capture and restore
-- ---------------------------------------------------------------------------------------------

local function Capture()
	local Character, Humanoid, Root = GetCharacter()
	local Camera = workspace.CurrentCamera
	local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")

	local Snapshot = {
		CameraType = Camera and Camera.CameraType,
		CameraCFrame = Camera and Camera.CFrame,
		CameraSubject = Camera and Camera.CameraSubject,
		FieldOfView = Camera and Camera.FieldOfView,

		Character = Character,
		Root = Root,
		RootCFrame = Root and Root.CFrame,
		RootAnchored = Root and Root.Anchored,

		Humanoid = Humanoid,
		WalkSpeed = Humanoid and Humanoid.WalkSpeed,
		JumpPower = Humanoid and Humanoid.JumpPower,
		JumpHeight = Humanoid and Humanoid.JumpHeight,
		AutoRotate = Humanoid and Humanoid.AutoRotate,

		-- The mode the player CHOSE, not a snapshot of raw Lighting. See LighthouseConfig.Void.
		LightingMode = LighthouseController.GetMode(),

		Guis = {},
	}

	if PlayerGui then
		for _, Child in ipairs(PlayerGui:GetChildren()) do
			-- ScreenFade's own gui is deliberately not touched: it is the thing covering the cut.
			if Child:IsA("ScreenGui") and Child.Name ~= "ScreenFade" and Child.Name ~= "MegaTreeFlash" then
				table.insert(Snapshot.Guis, { Gui = Child, Enabled = Child.Enabled })
			end
		end
	end

	pcall(function()
		Snapshot.CoreGui = StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.All)
	end)

	-- POST-PROCESSING, saved separately from the Lighting preset because the Lighthouse does not own
	-- it and would not put it back.
	--
	-- DepthOfField is the one that mattered. It blurs the skybox, and a blurred sun came through as a
	-- soft pink disc filling a third of the frame - the thing that made the first two captures look
	-- like a lens flare rather than a void. The shell hides the sky now, but a depth blur on a flat
	-- white wall is still wasted work with nothing to focus on.
	Snapshot.DepthOfField = Lighting:FindFirstChildOfClass("DepthOfFieldEffect")
	if Snapshot.DepthOfField then
		Snapshot.DepthOfFieldEnabled = Snapshot.DepthOfField.Enabled
	end

	-- Blur belongs to RIVET's MenuController, which tweens it to 0 and 10 as menus open. Forced to 0
	-- and PUT BACK, rather than left alone, so a cutscene entered with a menu open does not run
	-- behind a blur nobody can dismiss.
	Snapshot.Blur = Lighting:FindFirstChild("Blur")
	if Snapshot.Blur and Snapshot.Blur:IsA("BlurEffect") then
		Snapshot.BlurSize = Snapshot.Blur.Size
	else
		Snapshot.Blur = nil
	end

	return Snapshot
end

local function SetHudShown(Snapshot, Shown)
	for _, Entry in ipairs(Snapshot.Guis or {}) do
		if Entry.Gui and Entry.Gui.Parent then
			-- Restoring writes back what it WAS, not `true`: a panel that was closed must stay closed.
			Entry.Gui.Enabled = Shown and Entry.Enabled or false
		end
	end

	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, Shown and (Snapshot.CoreGui ~= false) or false)
	end)
	-- The modern topbar is not covered by SetCoreGuiEnabled on every client version, so it is asked
	-- separately. pcall'd because SetCore throws outright where the key is not registered yet.
	pcall(function()
		StarterGui:SetCore("TopbarEnabled", Shown)
	end)
end

local function Freeze(Snapshot)
	local Humanoid, Root = Snapshot.Humanoid, Snapshot.Root

	if Humanoid then
		Humanoid.WalkSpeed = 0
		Humanoid.JumpPower = 0
		Humanoid.JumpHeight = 0
		Humanoid.AutoRotate = false
		pcall(function()
			Humanoid:UnequipTools()
		end)

		-- PHYSICS IS NOT DECORATION HERE. In any other state Roblox's default Animate script keeps
		-- driving Idle and Freefall off the Humanoid's own state machine, and those fight the hover
		-- animation for the same joints - the rig ends up twitching between a float and a fall.
		pcall(function()
			Humanoid:ChangeState(Enum.HumanoidStateType.Physics)
		end)
	end

	if Root then
		Root.Anchored = true
		Root.AssemblyLinearVelocity = Vector3.zero
		Root.AssemblyAngularVelocity = Vector3.zero
	end

	if Snapshot.DepthOfField then
		Snapshot.DepthOfField.Enabled = false
	end
	if Snapshot.Blur then
		Snapshot.Blur.Size = 0
	end

	SetHudShown(Snapshot, false)
end

-- ---------------------------------------------------------------------------------------------
-- Stop
-- ---------------------------------------------------------------------------------------------

function MegaTreeCutscene.Stop()
	if not Running then
		return
	end
	Running = false
	RunToken += 1

	local Snapshot = Saved
	Saved = nil

	-- Each step is independently guarded, in the order that matters. Nothing below may be skipped
	-- because something above it failed.

	if RenderConnection then
		pcall(function()
			RenderConnection:Disconnect()
		end)
		RenderConnection = nil
	end

	if RenderBound then
		RenderBound = false
		pcall(function()
			RunService:UnbindFromRenderStep(RenderBindName)
		end)
	end

	for _, Connection in ipairs(Watchers) do
		pcall(function()
			Connection:Disconnect()
		end)
	end
	table.clear(Watchers)

	for _, Track in ipairs({ HoverTrack, TouchTrack }) do
		if Track then
			pcall(function()
				Track:Stop(0.2)
			end)
		end
	end
	HoverTrack, TouchTrack = nil, nil

	-- BEFORE the folder goes, though order does not actually matter here - the fairy's own voice
	-- lives INSIDE the folder and dies with it, and only the bed is parented outside.
	--
	-- A looped sound is the one thing in this file that can outlive the cutscene. Everything else is
	-- either a one-shot on Debris or a child of the void folder.
	pcall(StopAmbience)

	-- THE WORLD GETS ITS SOUND BACK.
	--
	-- This is the single funnel every teardown path reaches - the exit fade, the watchdog, death, the
	-- MaxSeconds timeout and an external Stop all come through here - so the release lives on one line
	-- rather than in five places that can drift apart. A leaked blackout is a permanently silent game
	-- with no error to point at, which makes this the highest-consequence line in the file.
	--
	-- Token-guarded, so a stale teardown cannot un-mute a blackout a later run has since started.
	if BlackoutToken then
		pcall(AudioBlackout.End, BlackoutToken)
		BlackoutToken = nil
	end

	table.clear(AmbientEmitters)

	if VoidFolder then
		pcall(function()
			VoidFolder:Destroy()
		end)
		VoidFolder = nil
	end

	pcall(function()
		LocalPlayer:SetAttribute("InCutscene", nil)
	end)

	if not Snapshot then
		return
	end

	-- CHARACTER FIRST, AND POSITION BEFORE ANCHORING. Unanchoring while still 6000 studs up drops
	-- them for however many frames it takes the CFrame write to land, which is a real fall with real
	-- fall damage.
	local Root = Snapshot.Root
	if Root and Root.Parent then
		pcall(function()
			Root.CFrame = Snapshot.RootCFrame
			Root.AssemblyLinearVelocity = Vector3.zero
			Root.AssemblyAngularVelocity = Vector3.zero
			Root.Anchored = Snapshot.RootAnchored == true
		end)
	end

	local Humanoid = Snapshot.Humanoid
	if Humanoid and Humanoid.Parent then
		pcall(function()
			Humanoid.WalkSpeed = Snapshot.WalkSpeed or 16
			Humanoid.JumpPower = Snapshot.JumpPower or 50
			Humanoid.JumpHeight = Snapshot.JumpHeight or 7.2
			Humanoid.AutoRotate = Snapshot.AutoRotate ~= false
			-- Hands the state machine back. Left in Physics the player can be moved but never plays a
			-- walk animation again.
			Humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
		end)
	end

	local Camera = workspace.CurrentCamera
	if Camera then
		pcall(function()
			Camera.CameraType = Snapshot.CameraType or Enum.CameraType.Custom
			if Snapshot.CameraSubject then
				Camera.CameraSubject = Snapshot.CameraSubject
			end
			Camera.FieldOfView = Snapshot.FieldOfView or 70
			if Snapshot.CameraCFrame then
				Camera.CFrame = Snapshot.CameraCFrame
			end
		end)
	end

	pcall(SetHudShown, Snapshot, true)

	pcall(function()
		if Snapshot.DepthOfField and Snapshot.DepthOfField.Parent then
			Snapshot.DepthOfField.Enabled = Snapshot.DepthOfFieldEnabled ~= false
		end
		if Snapshot.Blur and Snapshot.Blur.Parent then
			Snapshot.Blur.Size = Snapshot.BlurSize or 0
		end
	end)

	-- Lighting LAST, and back to the mode they chose rather than to remembered raw values.
	pcall(function()
		LighthouseController.Apply(Snapshot.LightingMode or "Day")
	end)

	-- OUT OF THE CUTSCENE: Marc's travel wipe [v3.9.54].
	--
	-- AFTER EVERY RESTORE ABOVE, deliberately. The wipe should cover the island the player is being
	-- handed back, not the void they are leaving - the void already has its own white, and two covers
	-- overlapping would read as one long blank rather than as a transition.
	--
	-- FIRES EXACTLY ONCE despite Stop() being called from five places, because Stop early-returns
	-- unless Running. That matters more here than anywhere else in this function: the other four
	-- callers are the abnormal paths - respawn, death, the MaxSeconds timeout, a throw - and those are
	-- precisely the exits worth covering, since they are the ones that snap rather than fade.
	--
	-- Spawned rather than awaited: Stop() is teardown and must never be held up by a cosmetic.
	if Config.TransitionEnabled ~= false then
		task.delay(tonumber(Config.TransitionDelaySeconds) or 0, function()
			pcall(TransitionController.Play, tonumber(Config.TransitionHoldSeconds))
		end)
	end
end

function MegaTreeCutscene.IsPlaying()
	return Running
end

-- ---------------------------------------------------------------------------------------------
-- Play
-- ---------------------------------------------------------------------------------------------

function MegaTreeCutscene.Play(_Biome, Options)
	Options = type(Options) == "table" and Options or {}

	if Config.Enabled == false then
		return false
	end
	if Running then
		return false
	end

	local Character, Humanoid, Root, Animator = GetCharacter()
	if not Character or not Humanoid or not Root then
		return false
	end

	local Camera = workspace.CurrentCamera
	if not Camera then
		return false
	end

	Running = true
	RunToken += 1
	local Token = RunToken
	LocalPlayer:SetAttribute("InCutscene", true)

	Saved = Capture()
	local Snapshot = Saved

	-- FAILSAFES ARMED BEFORE ANYTHING IS BUILT, so a throw during setup is already covered.
	task.delay(math.max(5, tonumber(Config.MaxSeconds) or 40), function()
		if RunToken == Token then
			warn("[MegaTreeCutscene] hit MaxSeconds without finishing - tearing down")
			MegaTreeCutscene.Stop()
		end
	end)

	table.insert(Watchers, LocalPlayer.CharacterAdded:Connect(function()
		MegaTreeCutscene.Stop()
	end))
	table.insert(Watchers, Humanoid.Died:Connect(function()
		MegaTreeCutscene.Stop()
	end))

	-- Everything below runs at the PEAK of the entry wash, so the void is built behind a fully white
	-- screen and the player never sees it being assembled.
	local function StartVoid()
	local Ok, Err = pcall(function()
		local Origin = ResolveOrigin()

		-- Created on the CLIENT and parented to workspace, so it never replicates. Step 2 of the
		-- verification checks this from the server, because getting it wrong means every other player
		-- watches a pile of logs hanging in the sky.
		VoidFolder = Instance.new("Folder")
		VoidFolder.Name = Config.FolderName or "_MegaTreeVoid"
		VoidFolder.Parent = workspace

		Freeze(Snapshot)

		Camera.CameraType = Enum.CameraType.Scriptable
		Camera.FieldOfView = (Config.CameraShots and Config.CameraShots[1] and Config.CameraShots[1].Fov) or 55

		-- WHERE THEY ACTUALLY ARE, not where they were when Play was called. The entry wash takes
		-- over two seconds and the player can still walk during it, so the snapshot taken before the
		-- fade would teleport them back a few studs on the way out.
		Snapshot.RootCFrame = Root.CFrame

		Root.CFrame = CFrame.new(Origin)

		LighthouseController.Apply(Config.LightingPreset or "Void")

		-- Built FIRST, so nothing is ever composited against the real sky for a frame.
		BuildShell(Origin)

		-- THE WORLD GOES SILENT HERE, at the peak of the wash rather than when Play was called. The
		-- tree's own fall is still audible under the white, which is right - that happened on the
		-- island, and the island is the thing being left.
		if Config.BlackoutEnabled ~= false then
			BlackoutToken = AudioBlackout.Begin(IsCutsceneSound)
		end

		BuildAmbientVfx(Origin)

		local Props = BuildDrift(Origin)
		local Fairy = BuildFairy(Origin)
		local FairyPrimary = Fairy and Fairy.PrimaryPart

		-- Measured ONCE, here, while the model is still in its authored pose. Every later frame drives
		-- the wings from these offsets rather than reading them back, which would accumulate the flap.
		local WingRig = CollectWings(Fairy)

		-- ============================================================================================
		-- THE STAGE DIRECTION - one fixed bearing that the whole cutscene is built around.
		--
		-- The camera hangs off THIS, not off the live player->fairy axis. Recomputing the basis every
		-- frame from where the fairy actually is means the camera rotates to follow it, which cancels
		-- exactly the motion the shot is supposed to show: measured, the fairy held within fifteen
		-- pixels of screen centre for the entire eleven second approach.
		--
		-- A fixed bearing also makes the fairy's lateral swing and its off-axis entry into real screen
		-- travel, and it removes the need to freeze anything part-way through - the orbit and the
		-- settle were already relying on a frozen basis, so now there is one basis for the whole run.
		-- ============================================================================================
		local Approach = math.random() * math.pi * 2
		local StageDir = Vector3.new(math.cos(Approach), 0, math.sin(Approach))

		-- StageDir x Up, which is the player's RIGHT. FairySide flips the whole shot to the other
		-- shoulder from ONE place: the side it enters from, the side it arcs on, and (through the
		-- camera offsets in config) the shoulder the camera finishes over. All three have to agree, or
		-- the fairy crosses the player mid-flight and the camera watches the wrong arm.
		local Side = (tonumber(Config.FairySide) or -1) < 0 and -1 or 1
		local Perp = Vector3.new(-math.sin(Approach), 0, math.cos(Approach)) * Side

		-- OFF THE AXIS ON PURPOSE. On it, the camera, the player and the fairy are collinear and the
		-- fairy projects to the same screen point however the camera aims - see FairyEntryOffsetStuds.
		local StartDistance = tonumber(Config.FairyStartDistance) or 95
		local FairyStart = Origin
			+ StageDir * StartDistance
			+ Perp * (tonumber(Config.FairyEntryOffsetStuds) or 40)
			+ Vector3.new(0, StartDistance * 0.12, 0)

		local FairyPosition = FairyStart
		if Fairy then
			Fairy:PivotTo(CFrame.new(FairyStart))
			-- UNPARENTED until its beat. It has a Highlight now, and a highlight is not fogged - a
			-- parked fairy would sit in frame as a hard outline for the four and a half seconds before
			-- it is supposed to exist. Same treatment the gravestone gets.
			Fairy.Parent = nil
		end

		HoverTrack = LoadTrack(Animator, Config.HoverAnimationId)
		if HoverTrack then
			HoverTrack.Priority = Enum.AnimationPriority.Action2
			HoverTrack.Looped = true
			HoverTrack:Play(tonumber(Config.HoverFadeSeconds) or 0.4)
		end

		-- WATCHDOG FOR A HOVER THAT NEVER ARRIVES.
		--
		-- An animation the experience lacks permission for does not throw and does not return nil - it
		-- hands back a perfectly ordinary track that stays at Length 0 and never plays. Freeze has
		-- already put the Humanoid into Physics to stop the default Animate script fighting the hover,
		-- so if the hover is not real the rig is left in a static pose with nothing driving it at all.
		--
		-- Length is 0 while an asset is still downloading too, so this waits rather than testing once.
		-- If it never resolves, the state machine is handed back and Roblox's own idle plays: a
		-- standing pose adrift in a white void is odd, a frozen one is broken.
		task.spawn(function()
			local Deadline = os.clock() + 3
			while os.clock() < Deadline do
				if RunToken ~= Token then
					return
				end
				if HoverTrack and HoverTrack.Length > 0 then
					return
				end
				task.wait(0.15)
			end

			if RunToken ~= Token then
				return
			end

			warn(string.format("[MegaTreeCutscene] hover animation %s never loaded "
				.. "(check the experience has access to the asset) - falling back to the default pose",
				tostring(Config.HoverAnimationId)))

			local _, Hum = GetCharacter()
			if Hum then
				pcall(function()
					Hum:ChangeState(Enum.HumanoidStateType.GettingUp)
				end)
			end
		end)

		PlayGlobalSound(Config.EnterSoundName)
		StartAmbience()

		-- THE GRAVESTONE waits unparented until its beat, rather than sitting in frame for the six
		-- seconds before it.
		-- TBLOX GUY, on the side OPPOSITE the fairy so the two never compete for the same part of the
		-- frame, and timed into the emptiest stretch of the cutscene: between the gravestone pass and the
		-- orbit the fairy is still a distant dot and nothing else is happening.
		local Tblox = BuildTblox()
		local TbloxShown, TbloxWaved, TbloxFaded = false, false, false
		local TbloxFadeSeconds = math.max(0.01, tonumber(Config.TbloxFadeSeconds) or 2)
		local TbloxAt = tonumber(Config.TbloxAt) or 6.5
		local TbloxApproach = math.max(0.1, tonumber(Config.TbloxApproachSeconds) or 4)
		local TbloxLeaveAt = tonumber(Config.TbloxLeaveAt) or 15.5
		local TbloxLeaveSeconds = math.max(0.1, tonumber(Config.TbloxLeaveSeconds) or 5.5)
		local TbloxTilt = math.rad(tonumber(Config.TbloxTiltDegrees) or 22)
		-- Perp is the FAIRY's side, so its negative is the far half of the frame - the empty half, since
		-- the camera sits over the left shoulder and biases its aim toward her.
		local TbloxSideDir = -Perp
		local TbloxSideStuds = tonumber(Config.TbloxSideStuds) or 12

		local TbloxHover = Origin
			+ StageDir * (tonumber(Config.TbloxHoverDistance) or 4)
			+ TbloxSideDir * TbloxSideStuds
			+ Vector3.new(0, tonumber(Config.TbloxHeight) or 4.5, 0)

		-- HE ENTERS ON THE FAIRY'S SIDE AND CROSSES TO THE FAR ONE, so his arrival is real screen travel
		-- rather than a dot swelling in place. High and shallow rather than far down the stage bearing:
		-- distance along the bearing is DEPTH, and depth does not read as movement.
		local TbloxStart = Origin
			+ StageDir * (tonumber(Config.TbloxStartDistance) or 30)
			+ Perp * (tonumber(Config.TbloxStartSideStuds) or 50)
			+ Vector3.new(0, tonumber(Config.TbloxStartHeight) or 22, 0)

		-- Carries on the way he was already going, so the exit is the same sweep continuing.
		local TbloxExit = TbloxHover + TbloxSideDir * 55 + StageDir * 25 + Vector3.new(0, 16, 0)

		local Gravestone = BuildGravestone()
		local GravestoneShown = false
		local GravestoneAt = tonumber(Config.GravestoneAt) or 6.5
		local GravestoneSpin = tonumber(Config.GravestoneSpin) or 0.12
		local GravestoneTravel = tonumber(Config.GravestoneTravelStuds) or 110

		-- IT CROSSES THE SHOT, rather than drifting on a random bearing and hoping.
		--
		-- It used to get its own angle out of math.random, which meant that on plenty of runs the one
		-- object in the void with a story attached passed somewhere behind the camera and was never
		-- seen at all. The camera looks along StageDir for the whole cutscene, so the headstone is now
		-- placed IN FRONT of the player at PassDistance and travels laterally across that view. It is
		-- deterministic: it is always in shot, always at a readable size, always at the same moment.
		--
		-- Depth keeps it clear of the fairy, which converges from much further out.
		local GraveStart = Origin
			+ StageDir * (tonumber(Config.GravestonePassDistance) or 34)
			- Perp * (GravestoneTravel * 0.5)
			+ Vector3.new(0, -5, 0)
		local GraveVelocity = Perp * (GravestoneTravel / math.max(1, tonumber(Config.GravestoneSeconds) or 22))

		-- IT FACES THE CAMERA, because it has writing on it.
		--
		-- It used to get a fully random tumble like any other prop, and a headstone drifting past
		-- backwards is a rock - the capture that caught this had "RIP TIMBER 1" mirrored. The camera
		-- looks along StageDir all cutscene, so the stone's front is turned back along -StageDir.
		--
		-- The tumble becomes a WOBBLE about that heading rather than a free spin: still adrift, still
		-- legible. Three frequencies that do not divide into each other so it never settles into an
		-- obvious cycle.
		local GraveFacing = CFrame.lookAt(Vector3.zero, -StageDir)
		local GraveWobble = 0

		local Clock = 0
		local Touched = false

		-- Clamped in order, so a config with the beats out of sequence degrades to a squashed cutscene
		-- rather than to a divide by zero.
		local SpawnAt = tonumber(Config.FairySpawnAt) or 4.5
		local OrbitAt = math.max(SpawnAt + 0.5, tonumber(Config.OrbitAt) or 11.5)
		local SettleAt = math.max(OrbitAt + 0.5, tonumber(Config.SettleAt) or 17)
		local TouchAt = math.max(SettleAt + 0.2, tonumber(Config.TouchAt) or 18.5)

		local DriftRadius = tonumber(Config.PlayerDriftRadius) or 3.2
		local DriftSpeed = tonumber(Config.PlayerDriftSpeed) or 0.17
		local BobHeight = tonumber(Config.PlayerBobHeight) or 1.1
		local BobSpeed = tonumber(Config.PlayerBobSpeed) or 0.29
		local YawSpeed = tonumber(Config.PlayerYawSpeed) or 0.06

		local OrbitRadius = tonumber(Config.OrbitRadius) or 7
		local OrbitHeight = tonumber(Config.OrbitHeight) or 1.8
		local OrbitTurns = tonumber(Config.OrbitTurns) or 1.5

		local ArriveOffset = typeof(Config.FairyArriveOffset) == "Vector3" and Config.FairyArriveOffset
			or Vector3.new(0, 1.4, -3.2)

		-- The rig is R15, so this is a real part. Resolved ONCE - the character cannot be swapped
		-- mid-cutscene without CharacterAdded tearing the whole thing down anyway - but re-checked for
		-- .Parent each frame, because it CAN be destroyed under us.
		local HandPart = Character:FindFirstChild(Config.FairyHandPartName or "LeftHand")
		local HandOut = tonumber(Config.FairyHandOutStuds) or 2.1
		local HandUp = tonumber(Config.FairyHandUpStuds) or 0.9
		if not HandPart then
			warn(string.format("[MegaTreeCutscene] no %q on the character - the fairy will settle in "
				.. "front of them instead of landing on the hand",
				tostring(Config.FairyHandPartName or "RightHand")))
		end

		-- 0 until the settle begins, 1 once it is resting on the hand. Damps the idle yaw out.
		local Landed = 0

		-- IT SHRINKS ON THE WAY IN. Far away it has to be big enough to notice arriving in an empty
		-- white frame; on a hand it has to be small enough that petting it reads as petting something.
		-- Held as SCALE NUMBERS rather than re-measuring a bounding box every frame, which is what
		-- ResizeTo would do - the ratio is fixed, so it only has to be worked out once.
		local BigScale = 1
		pcall(function()
			BigScale = Fairy and Fairy:GetScale() or 1
		end)
		local LandScale = BigScale
			* ((tonumber(Config.FairyLandSizeStuds) or 1.8) / math.max(0.05, tonumber(Config.FairySizeStuds) or 3))
		-- Integrated rather than Clock * speed, so damping the RATE does not make the angle jump.
		local SpinAngle = 0

		local CameraRadius = tonumber(Config.CameraDriftRadius) or 2.6
		local CameraSpeed = tonumber(Config.CameraDriftSpeed) or 0.13
		local MoveFraction = math.clamp(tonumber(Config.CameraMoveFraction) or 0.75, 0.05, 1)

		-- Sorted, so the shot list can be written in any order in config.
		local Shots = {}
		for _, Shot in ipairs(Config.CameraShots or {}) do
			if typeof(Shot.Offset) == "Vector3" then
				table.insert(Shots, Shot)
			end
		end
		table.sort(Shots, function(A, B)
			return (A.At or 0) < (B.At or 0)
		end)
		if #Shots == 0 then
			Shots = { { At = 0, Offset = Vector3.new(4.5, 2.6, 17), LookBias = 0.4, Fov = 68 } }
		end

		-- ============================================================================================
		-- SHOTS ARE INTERPOLATED IN POLAR, NOT IN A STRAIGHT LINE.
		--
		-- Lerping the offset vector directly walks the camera along a CHORD between the two positions,
		-- and the swing from behind the player (0, 0, +14) to in front of them (0, 0, -12) is a chord
		-- that passes straight through their head. Measured: the camera read as behind the player at
		-- t=13.7 and in front at t=14.6, with nothing in between - not a swing, a jump cut through the
		-- character.
		--
		-- Interpolating the ANGLE around the player and the RADIUS from them separately makes the same
		-- pair of keys an arc: the camera holds its distance and sweeps round the side. Which side is
		-- whichever is shorter, which is all a half-turn cares about.
		-- ============================================================================================
		local function ToPolar(Offset)
			return math.atan2(Offset.X, Offset.Z), math.sqrt(Offset.X * Offset.X + Offset.Z * Offset.Z), Offset.Y
		end

		local function ShotAt(Now)
			local Before, After = Shots[1], nil
			for _, Shot in ipairs(Shots) do
				if (Shot.At or 0) <= Now then
					Before = Shot
				else
					After = Shot
					break
				end
			end

			if not After then
				return Before.Offset, Before.LookBias or 0.4, Before.Fov or 68
			end

			-- MoveFraction below 1 means the camera ARRIVES EARLY and then holds. That hold is what
			-- makes a move read as a deliberate camera move; interpolating the whole way to the next
			-- key instead gives a permanent slow creep that never settles anywhere.
			local Span = math.max(0.05, (After.At or 0) - (Before.At or 0))
			local Alpha = math.clamp((Now - (Before.At or 0)) / (Span * MoveFraction), 0, 1)
			local Eased = TweenService:GetValue(Alpha, Enum.EasingStyle.Quint, Enum.EasingDirection.InOut)

			local FromAngle, FromRadius, FromY = ToPolar(Before.Offset)
			local ToAngle, ToRadius, ToY = ToPolar(After.Offset)

			-- Wrapped to the shortest arc, so a swing never takes the long way round.
			local Turn = (ToAngle - FromAngle + math.pi) % (math.pi * 2) - math.pi
			local Angle = FromAngle + Turn * Eased
			local Radius = FromRadius + (ToRadius - FromRadius) * Eased

			local FromBias, ToBias = Before.LookBias or 0.4, After.LookBias or 0.4
			local FromFov, ToFov = Before.Fov or 68, After.Fov or 68

			return Vector3.new(math.sin(Angle) * Radius, FromY + (ToY - FromY) * Eased, math.cos(Angle) * Radius),
				FromBias + (ToBias - FromBias) * Eased,
				FromFov + (ToFov - FromFov) * Eased
		end

		-- One basis for the whole run, built from the stage direction. See the header above.
		local StageBasisRotation = CFrame.lookAt(Vector3.zero, StageDir) - Vector3.zero
		local OrbitEntryAngle = math.atan2(StageDir.Z, StageDir.X)
		local SettleFrom = nil
		-- The heading held from the settle onward. See the feedback-loop comment at the facing block.
		local SettleFacing = nil
		-- Where the fairy comes to rest, held as an offset from the ROOT so it follows the body's slow
		-- drift but not the arm. Set once, when the settle finishes. See the settle branch.
		local RestOffset = nil
		local FairyShown = false

		-- ============================================================================================
		-- BOUND AFTER THE CHARACTER STEP, NOT TO RenderStepped.
		--
		-- RenderStepped fires BEFORE Roblox applies the frame's animation, so anything that reads an
		-- animated part there is reading LAST frame's pose. The fairy is supposed to ride the player's
		-- right hand through the pet animation, and on RenderStepped it sat a consistent 1.95 studs
		-- from a hand it was told to sit 1.1 from - the whole gap was one frame of arm movement.
		--
		-- Character + 1 runs immediately after the animation update, so the hand CFrame read here is
		-- the one being drawn this frame.
		-- ============================================================================================
		RenderBound = true
		RunService:BindToRenderStep(RenderBindName, Enum.RenderPriority.Character.Value + 1, function(Delta)
			if RunToken ~= Token then
				return
			end
			Clock += Delta

			-- THE PLAYER, adrift. Two frequencies that do not divide into each other, so the path never
			-- visibly repeats inside the runtime.
			local DriftPosition = Origin + Vector3.new(
				math.sin(Clock * DriftSpeed) * DriftRadius,
				math.sin(Clock * BobSpeed) * BobHeight,
				math.cos(Clock * DriftSpeed * 0.73) * DriftRadius
			)

			-- ---------------------------------------------------------------------------------
			-- THE FAIRY, in three beats: it closes, it circles you, it settles in front of you.
			-- ---------------------------------------------------------------------------------
			local Bob = math.sin(Clock * (tonumber(Config.FairyBobSpeed) or 1.1))
				* (tonumber(Config.FairyBobHeight) or 1.6)

			if Clock < SpawnAt then
				FairyPosition = FairyStart

			elseif Clock < OrbitAt then
				-- APPROACH. It aims at the point where the orbit will begin rather than at the player,
				-- so the two beats join without a corner.
				local Alpha = math.clamp((Clock - SpawnAt) / (OrbitAt - SpawnAt), 0, 1)
				local Eased = TweenService:GetValue(Alpha, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)

				local Entry = DriftPosition + StageDir * OrbitRadius + Vector3.new(0, OrbitHeight, 0)
				local Straight = FairyStart:Lerp(Entry, Eased)
				local Swing = Perp * math.sin(Eased * math.pi) * (tonumber(Config.FairySwingStuds) or 30)

				FairyPosition = Straight + Swing + Vector3.new(0, Bob * (1 - Eased * 0.75), 0)

			elseif Clock < SettleAt then
				-- ORBIT. It circles you while you turn to keep it in sight.
				--
				-- Circling is the only motion that reads unambiguously against a background with no
				-- features in it: something crossing your view over and over cannot be mistaken for
				-- something standing still, which is exactly what the head-on approach was mistaken for.
				local Alpha = math.clamp((Clock - OrbitAt) / (SettleAt - OrbitAt), 0, 1)
				local Eased = TweenService:GetValue(Alpha, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
				local Angle = OrbitEntryAngle + Eased * OrbitTurns * math.pi * 2

				FairyPosition = DriftPosition + Vector3.new(
					math.cos(Angle) * OrbitRadius,
					OrbitHeight + Bob * 0.4,
					math.sin(Angle) * OrbitRadius
				)

				-- Held for the settle to start from, so that beat begins wherever the circle ended.
				SettleFrom = FairyPosition

			else
				-- SETTLE, AND IT LANDS ON THE RIGHT HAND.
				--
				-- The target is read from the HAND'S OWN CFRAME every frame, not resolved once into a
				-- world point. The pet animation moves that arm, and a fairy dropped at a fixed spot
				-- would hang in the air while the hand slid out from under it. Riding the hand is what
				-- makes it read as landed rather than as parked nearby.
				local Alpha = math.clamp((Clock - SettleAt) / math.max(0.1, TouchAt - SettleAt), 0, 1)
				local Eased = TweenService:GetValue(Alpha, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

				local Target

				if RestOffset then
					-- ============================================================
					-- ARRIVED. IT HOLDS STILL AND THE PLAYER REACHES TO IT.
					--
					-- Tracking the hand THROUGH the pet animation was the first
					-- attempt and read as welded - the fairy snapped around with
					-- every frame of the arm, which is what a held object does,
					-- not what a creature perched in the air does.
					--
					-- Frozen against the ROOT, not the world: the player is still
					-- drifting, and a world-pinned fairy would be left behind.
					-- The root moves slowly and smoothly; the arm does not.
					-- ============================================================
					Target = DriftPosition + RestOffset
				else
					local Hand = HandPart and HandPart.Parent and HandPart
					if Hand then
						-- WORLD SPACE, deliberately. Offsetting in the HAND'S space put the fairy inside
						-- the player's arm: an R15 hand's local Y axis runs up the forearm, so "above the
						-- hand" in hand space is "into the limb" in practice.
						--
						-- Outward is measured from the ROOT to the hand, so it always points away from
						-- the body whatever the arm is doing - which is what makes intersection
						-- impossible rather than merely unlikely.
						local Outward = Hand.Position - DriftPosition
						Outward = Vector3.new(Outward.X, 0, Outward.Z)
						-- Perp already carries FairySide, so it is the side the hand is on. Used only if
						-- the hand sits directly over the root, where outward is undefined.
						Outward = Outward.Magnitude > 0.1 and Outward.Unit or Perp

						Target = Hand.Position + Outward * HandOut + Vector3.new(0, HandUp, 0)
					else
						-- R6, or a character that went away mid-cutscene.
						Target = DriftPosition
							+ StageDir * math.abs(ArriveOffset.Z)
							+ Vector3.new(0, ArriveOffset.Y, 0)
					end

					-- The moment the approach completes, that spot becomes the resting place and the
					-- hand stops being consulted at all.
					if Alpha >= 1 then
						RestOffset = Target - DriftPosition
					end
				end

				-- The travelling bob hands over to a small resting hover, so it is clearly alive without
				-- drifting away from a hand reaching for it.
				local Hover = math.sin(Clock * (tonumber(Config.FairyRestBobSpeed) or 1.6))
					* (tonumber(Config.FairyRestBobHeight) or 0.18)

				FairyPosition = (SettleFrom or Target):Lerp(Target, Eased)
					+ Vector3.new(0, Bob * 0.25 * (1 - Eased) + Hover * Eased, 0)
				Landed = Eased
			end

			if Fairy and Clock >= SpawnAt then
				if not FairyShown then
					FairyShown = true
					Fairy.Parent = VoidFolder
				end
				-- The idle yaw is DAMPED OUT as it lands. A creature that has settled on a hand and is
				-- still revolving on the spot reads as an object on a turntable.
				SpinAngle += Delta * (tonumber(Config.FairySpinSpeed) or 1.2) * (1 - Landed)

				-- Drawn in as it settles, on the same curve as the approach to the hand, so shrinking
				-- and arriving are one movement rather than two things happening at once.
				if LandScale ~= BigScale then
					pcall(function()
						Fairy:ScaleTo(BigScale + (LandScale - BigScale) * Landed)
					end)
				end

				Fairy:PivotTo(CFrame.new(FairyPosition) * CFrame.Angles(0, SpinAngle, 0))

				-- AFTER the pivot, always: every wing is placed from the body's CFrame for this frame.
				-- The beat drops to a fraction once it has landed rather than stopping dead - a bee at
				-- rest still shivers, and a creature that freezes completely reads as a prop.
				local RestScale = tonumber(Config.FairyWingRestScale) or 0.18
				DriveWings(WingRig, Clock, 1 - (1 - RestScale) * Landed)
			end

			-- THE STARE, and BEFORE it, facing away from the camera.
			--
			-- The base heading is the STAGE BEARING, which is where the fairy comes from and therefore
			-- directly away from the camera sitting behind them. This used to be a free-running yaw that
			-- pointed wherever it happened to point when the cutscene started, so some runs opened on the
			-- back of their head and others on their face. A sway about a fixed heading is deterministic
			-- and still alive.
			--
			-- Then LOCKED ON from the moment it starts circling: without that you would be watching
			-- someone ignore a fairy.
			local Sway = math.sin(Clock * YawSpeed) * (tonumber(Config.PlayerFaceSwayRadians) or 0.35)
			local DriftCFrame = CFrame.lookAt(DriftPosition, DriftPosition + StageDir)
				* CFrame.Angles(0, Sway, 0)

			if Clock >= SettleAt then
				-- ============================================================================
				-- THE HEADING FREEZES THE MOMENT THE FAIRY STARTS LANDING, AND IT HAS TO.
				--
				-- From SettleAt the fairy is positioned from the RIGHT HAND'S CFrame - and the
				-- hand is part of the character, so its position depends on the character's
				-- rotation. Telling the character to turn and face the fairy at the same time
				-- closes a POSITIVE FEEDBACK LOOP: the player turns toward the hand, which moves
				-- the hand, which moves the fairy, which moves the target it is turning toward.
				-- Any angular error is amplified every frame and the character spins on the spot.
				--
				-- Nothing is touching anything - the root is anchored and every part in the void
				-- has CanCollide off. It is a control loop, not physics.
				--
				-- The stare belongs to the ORBIT, where the fairy circles at OrbitRadius on a path
				-- that does not depend on the player's facing at all. Once it comes in to land,
				-- the player holds the heading they finished the orbit on - which, at OrbitTurns 1,
				-- is the stage bearing, exactly where the shoulder camera expects them.
				-- ============================================================================
				if not SettleFacing then
					local Flat = Vector3.new(FairyPosition.X, DriftPosition.Y, FairyPosition.Z)
					local Toward = Flat - DriftPosition
					SettleFacing = CFrame.lookAt(
						Vector3.zero,
						Toward.Magnitude > 0.1 and Toward.Unit or StageDir
					)
				end
				-- A breath of sway on top, so six seconds of held heading does not read as a freeze.
				-- SAFE because it is driven by the clock alone: it moves the hand, and therefore the
				-- fairy riding it, but nothing reads the fairy back to decide which way to face. That
				-- one-directional flow is the whole difference between this and the spin.
				local Settled = math.sin(Clock * 0.55) * 0.05
				DriftCFrame = CFrame.new(DriftPosition) * SettleFacing * CFrame.Angles(0, Settled, 0)
			else
				local Flat = Vector3.new(FairyPosition.X, DriftPosition.Y, FairyPosition.Z)
				if (Flat - DriftPosition).Magnitude > 0.1 then
					local FaceAlpha = 1
					if Clock < OrbitAt then
						-- Ramped across the back half of the approach, so the turn to face it is a
						-- reaction to something arriving rather than a stare held from before it
						-- existed.
						local Approached = math.clamp((Clock - SpawnAt) / math.max(0.1, OrbitAt - SpawnAt), 0, 1)
						FaceAlpha = math.clamp((Approached - 0.45) / 0.55, 0, 1)
					end
					DriftCFrame = DriftCFrame:Lerp(CFrame.lookAt(DriftPosition, Flat), FaceAlpha)
				end
			end

			Root.CFrame = DriftCFrame

			-- ---------------------------------------------------------------------------------
			-- THE CAMERA.
			--
			-- The basis is FIXED to the stage bearing for the whole run. Two separate failures come from
			-- letting it track the live player->fairy axis instead:
			--
			--   on the APPROACH it rotates to follow the fairy, cancelling the lateral motion that is
			--   the only thing making the flight readable - the fairy held screen centre for eleven
			--   seconds
			--
			--   on the ORBIT the axis sweeps a full turn, so the camera would sweep with it, pinning the
			--   fairy in place and dragging the entire void around the player
			-- ---------------------------------------------------------------------------------
			-- ROTATION fixed to the stage bearing, POSITION following the drifting player. Fixing both
			-- would anchor the shot in space and let them slowly float out of it.
			local Basis = CFrame.new(DriftPosition) * StageBasisRotation

			local Offset, LookBias, Fov = ShotAt(Clock)
			local CameraPosition = (Basis * CFrame.new(Offset)).Position
				+ Vector3.new(
					math.sin(Clock * CameraSpeed) * CameraRadius,
					math.sin(Clock * CameraSpeed * 1.31) * CameraRadius * 0.4,
					math.cos(Clock * CameraSpeed * 0.87) * CameraRadius
				)

			-- LOOKBIAS, NOT THE FAIRY, and this one line is most of the fix.
			--
			-- Aiming exactly at the fairy pinned it to (764, 365) of a 1528x729 viewport - dead centre,
			-- measured, every frame of the approach. An object at screen centre against a background
			-- with no features in it does not appear to move AT ALL, however fast it is really
			-- travelling. Aiming between the two puts it off centre, and off centre is what lets it
			-- visibly cross the frame.
			local LookTarget = DriftPosition:Lerp(FairyPosition, math.clamp(LookBias, 0, 1))
			Camera.CFrame = CFrame.lookAt(CameraPosition, LookTarget)
			Camera.FieldOfView = Fov

			-- THE GRAVESTONE. One slow pass, parented only when its beat arrives.
			if Gravestone then
				if not GravestoneShown and Clock >= GravestoneAt then
					GravestoneShown = true
					Gravestone.Parent = VoidFolder
				end

				if GravestoneShown then
					GraveWobble += Delta
					Gravestone:PivotTo(
						CFrame.new(GraveStart + GraveVelocity * (Clock - GravestoneAt))
							* GraveFacing
							* CFrame.Angles(
								math.sin(GraveWobble * GravestoneSpin * 2.3) * 0.22,
								math.sin(GraveWobble * GravestoneSpin * 1.7) * 0.30,
								math.sin(GraveWobble * GravestoneSpin * 3.1) * 0.16
							)
					)
				end
			end

			-- TBLOX GUY. Flies in, pulls up in front of the player, waves, drifts back out.
			if Tblox then
				if not TbloxShown and Clock >= TbloxAt then
					TbloxShown = true

					-- INVISIBLE BEFORE HE IS PARENTED, not on the frame after. Parenting him opaque and
					-- fading from the next frame shows one full-strength frame of him, which is the exact
					-- pop the fade exists to remove.
					SetTbloxAlpha(Tblox, 0)
					Tblox.Model.Parent = VoidFolder

					-- THE PLAYER'S OWN HOVER, not the standing Idle the model shipped with. "Drift into
					-- space like me" - two people adrift in the same void should be adrift the same way,
					-- and the wave then layers over it exactly as the pet animation layers over the
					-- player's. Falls back to his Idle, so a missing hover is never a T-pose.
					local BaseId = Config.TbloxHoverAnimationId or Config.HoverAnimationId or Tblox.IdleId
					if BaseId then
						local Base = LoadTrack(Tblox.Animator, BaseId)
						if Base then
							Base.Priority = Enum.AnimationPriority.Core
							Base.Looped = true
							Base:Play(0.3)
						end
					end
				end

				if TbloxShown then
					-- THE FADE IN, over the FIRST part of the approach rather than all of it. He finishes
					-- resolving while still a long way out, so what the player watches is a figure that
					-- came out of the white and is now flying toward them - not a figure that is still
					-- assembling itself as it arrives.
					-- Sine in-out rather than a linear ramp: a linear fade off zero registers as a hard
					-- edge on the first frame it is no longer fully transparent.
					if not TbloxFaded then
						local FadeAlpha = math.clamp((Clock - TbloxAt) / TbloxFadeSeconds, 0, 1)
						SetTbloxAlpha(Tblox, TweenService:GetValue(
							FadeAlpha,
							Enum.EasingStyle.Sine,
							Enum.EasingDirection.InOut
						))

						-- Latched, so this stops writing transparency to every part of the rig every frame
						-- for the remaining twenty seconds.
						TbloxFaded = FadeAlpha >= 1
					end

					local Approached = math.clamp((Clock - TbloxAt) / TbloxApproach, 0, 1)
					-- SINE IN-OUT, NOT QUINT-OUT. Quint put him within a few studs of the hover point in
					-- the first second and left him parked there - so the crossing was over before anyone
					-- saw it, and the only thing still moving was the camera, which swung him off the
					-- right edge of frame for two seconds and back. Measured: off screen for 74 of 246
					-- samples. Spreading the travel evenly is what makes it read as a drift across.
					local Eased = TweenService:GetValue(Approached, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)

					local Position, Tilt
					if Clock < TbloxLeaveAt then
						Position = TbloxStart:Lerp(TbloxHover, Eased)
						-- A LAZY ROLL THAT RIGHTS ITSELF, not a nose-down lean. He used to pitch into the
						-- direction of travel, which is what a person FLYING does. He is adrift, like the
						-- player.
						Tilt = TbloxTilt * (1 - Eased)
					else
						local Away = math.clamp((Clock - TbloxLeaveAt) / TbloxLeaveSeconds, 0, 1)
						local AwayEased = TweenService:GetValue(Away, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
						Position = TbloxHover:Lerp(TbloxExit, AwayEased)
						Tilt = TbloxTilt * AwayEased
					end

					-- ADRIFT ON THE SPOT, the same lissajous shape the player is on. A dead-still hover in
					-- a weightless void is the one thing that would give him away as a prop.
					local DriftRadius = tonumber(Config.TbloxDriftRadius) or 1.5
					local DriftSpeed = tonumber(Config.TbloxDriftSpeed) or 0.29
					Position += Vector3.new(
						math.sin(Clock * DriftSpeed) * DriftRadius,
						math.sin(Clock * (tonumber(Config.TbloxBobSpeed) or 1.05))
							* (tonumber(Config.TbloxBobHeight) or 0.45),
						math.cos(Clock * DriftSpeed * 0.77) * DriftRadius
					)

					-- FACING THE PLAYER, which is the entire point of a wave. Flattened to the horizontal
					-- so he does not tip forward to look down at them from above.
					local Flat = Vector3.new(DriftPosition.X, Position.Y, DriftPosition.Z)
					local Facing = (Flat - Position).Magnitude > 0.1
						and CFrame.lookAt(Position, Flat)
						or CFrame.new(Position)

					-- Rolled about his own forward axis, with a slow sway on top, so even settled he is
					-- never perfectly upright.
					Tblox.Root.CFrame = Facing
						* CFrame.Angles(
							math.sin(Clock * 0.41) * 0.05,
							0,
							Tilt + math.sin(Clock * 0.33) * 0.06
						)

					-- THE WAVE, fired once and only after he has actually pulled up. Started with the
					-- approach it would play out while he was still a dot in the distance.
					if not TbloxWaved and Approached >= 1
						and Clock >= TbloxAt + TbloxApproach + (tonumber(Config.TbloxWaveDelay) or 0.25)
					then
						TbloxWaved = true
						if Tblox.WaveId then
							local Wave = LoadTrack(Tblox.Animator, Tblox.WaveId)
							if Wave then
								Wave.Priority = Enum.AnimationPriority.Action
								-- ONCE. A looped wave stops reading as a greeting after the second
								-- pass and starts reading as a stuck animation; the hover track
								-- underneath takes the arm back when this ends.
								Wave.Looped = false
								Wave:Play(0.25)
							end
						end
					end
				end
			end

			-- THE DEBRIS. Straight-line drift plus tumble, recycled to the far shell once it leaves.
			for _, Prop in ipairs(Props) do
				Prop.Position += Prop.Velocity * Delta
				Prop.Rotation = Prop.Rotation * CFrame.Angles(
					Prop.Spin.X * Delta,
					Prop.Spin.Y * Delta,
					Prop.Spin.Z * Delta
				)

				-- Recycled at BOTH ends. Too far is the obvious one; too near matters just as much,
				-- because a prop drifts in a straight line and nothing otherwise stops it flying
				-- through the lens - which is how a mushroom cap ended up filling a third of a frame.
				--
				-- Measured against the CAMERA for the near test and the ORIGIN for the far one: what
				-- matters close up is what the shot can see, and far away it is where the fog is.
				local Outer = tonumber(Config.DriftOuterRadius) or 130
				local TooFar = (Prop.Position - Origin).Magnitude > Outer
				local TooNear = (Prop.Position - CameraPosition).Magnitude
					< (tonumber(Config.DriftMinDistance) or 30)

				-- BUT ONLY WHERE IT CANNOT BE SEEN HAPPENING, and that gate is the whole point.
				--
				-- Distance alone was not enough for either end. The near test fired at 30 studs from the
				-- lens, which is comfortably IN FRAME - so a prop drifting toward the player was snatched
				-- away while they were watching it, which is indistinguishable from the prop being
				-- deleted. The far test assumed anything past the shell was already lost in fog, but the
				-- shell radius sits inside FogEnd, so those were going at partial opacity.
				--
				-- A prop that wants to recycle but is visible simply keeps flying. A near one passes the
				-- lens and recycles once it is behind it; a far one carries on into the fog and recycles
				-- when the white takes it. Nothing is ever removed from a frame the player is looking at.
				if (TooFar or TooNear) and IsHiddenFromLens(Prop.Position) then
					-- Respawned DEEP IN the fog rather than at the edge of the shell, so it is already
					-- pure white when it reappears and is never seen being placed.
					Prop.Position = ShellPoint(Origin, Outer * 0.8, Outer)
				end

				if Prop.Instance.Parent then
					Prop.Instance:PivotTo(CFrame.new(Prop.Position) * Prop.Rotation)
				end
			end

			-- THE TOUCH, fired once.
			if not Touched and Clock >= TouchAt then
				Touched = true

				TouchTrack = LoadTrack(Animator, Config.TouchAnimationId)
				if TouchTrack then
					-- ABOVE the hover, not instead of it, so the glide resumes underneath when the pet
					-- ends rather than the rig snapping to a default pose for the last beat. Same
					-- layering ToolAnimator uses for a swing over a tool idle.
					TouchTrack.Priority = Enum.AnimationPriority.Action4
					TouchTrack.Looped = false
					if TouchTrack.IsPlaying then
						TouchTrack:Stop(0)
					end
					TouchTrack:Play(tonumber(Config.TouchFadeSeconds) or 0.25)
				end

				-- The pulse waits for the hand to actually get there. Fired with the animation it lands
				-- early and reads as the fairy going off by itself.
				task.delay(math.max(0, tonumber(Config.TouchContactOffset) or 0.9), function()
					if RunToken ~= Token or not FairyPrimary or not FairyPrimary.Parent then
						return
					end

					PlayGlobalSound(Config.TouchSoundName)

					-- Same frame as the sound and as the fairy's own pulse below, so the contact reads as
					-- ONE event rather than as three things that happened near each other.
					PlayTouchVfx(FairyPrimary.Position)

					local Seconds = math.max(0.1, tonumber(Config.PulseSeconds) or 0.8)

					-- NO SCALE-UP ON CONTACT. There used to be one, to sell the touch when there is no
					-- light to flare in a white void - but it fought the whole point of the landing. The
					-- fairy spends the settle drawing DOWN to hand size so it can be petted, and then
					-- swelled back up the instant it was. The contact is carried by the particle burst and
					-- the sound instead, and the fairy stays the size it landed at.

					-- Kept behind the same flag the light is built under, so the two cannot disagree.
					local Light = FairyPrimary:FindFirstChild("_FairyLight")
					if Light then
						TweenService:Create(Light, TweenInfo.new(Seconds, Enum.EasingStyle.Quad), {
							Brightness = (tonumber(Config.FairyLightBrightness) or 6)
								* math.max(1, tonumber(Config.PulseScale) or 3.5),
							Range = (tonumber(Config.FairyLightRange) or 26) * 2,
						}):Play()
					end

					for _, Descendant in ipairs(FairyPrimary.Parent:GetDescendants()) do
						if Descendant:IsA("ParticleEmitter") then
							pcall(function()
								Descendant:Emit(40)
							end)
						end
					end
				end)
			end
		end)

		-- THE EXIT. Torn down at the PEAK of the fade, so the void is never seen being deleted - the
		-- same contract the kill flash uses to hide the tree.
		task.delay(math.max(0.1, tonumber(Config.ExitAt) or 19.5), function()
			if RunToken ~= Token then
				return
			end

			-- The ambient motes stop being BORN here rather than being deleted with the folder, so the
			-- last of them fade out over their own lifetime underneath the wash. Particles that vanish
			-- mid-air are the one thing a white screen does not hide.
			for _, Emitter in ipairs(AmbientEmitters) do
				pcall(function()
					Emitter.Enabled = false
				end)
			end

			ScreenFade.Play({
				Name = "MegaTreeCutsceneExit",
				InSeconds = tonumber(Config.ExitFadeInSeconds) or 2,
				HoldSeconds = tonumber(Config.ExitHoldSeconds) or 0.4,
				OutSeconds = tonumber(Config.ExitFadeOutSeconds) or 1.6,
				OnPeak = function()
					if RunToken == Token then
						MegaTreeCutscene.Stop()
					end
				end,
			})
		end)
	end)

	if not Ok then
		warn(string.format("[MegaTreeCutscene] threw during setup, tearing down: %s", tostring(Err)))
		MegaTreeCutscene.Stop()
	end
	end

	-- The wash that swallows the tree and opens onto the void, in one tween. Its OUT leg is the
	-- reveal, which is why there is no separate reveal fade to keep in step with anything.
	ScreenFade.Play({
		Name = "MegaTreeFlash",
		InSeconds = tonumber(Config.EnterFadeInSeconds) or 1.5,
		HoldSeconds = tonumber(Config.EnterHoldSeconds) or 0.75,
		OutSeconds = math.max(0.1, tonumber(Config.RevealSeconds) or 2.5),
		OnPeak = function()
			if RunToken ~= Token then
				return
			end

			-- The caller's business at full white - for a kill, hiding the tree. Before the void is
			-- built, so a throw in the caller cannot leave a half-built void behind.
			if Options.OnWhite then
				pcall(Options.OnWhite)
			end

			-- Beside the tree and for the same reason: at full white, nothing is seen disappearing.
			UnequipTools()

			StartVoid()
		end,
	})

	return true
end

return MegaTreeCutscene
