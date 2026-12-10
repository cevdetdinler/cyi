-- ItemSpawnController.luau
-- Client feel for rare spawned props: the burst when one appears, the swing that sets it off, and the
-- explosion when it does.
--
-- Owns none of the logic. The server decides what spawns, whether a pop is allowed, and what it pays.
-- This module watches the tag for arrivals, asks to pop when the player swings next to one, and
-- watches the "Exploded" attribute for the payoff.
--
-- API:
--   ItemSpawnController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local InputService = require(RivetClient:WaitForChild("Input"):WaitForChild("InputService"))
local PlayerSettings = require(Shared:WaitForChild("RIVET"):WaitForChild("Player"):WaitForChild("PlayerSettings"))
-- Particles is read through here, not PlayerSettings, because POTATO MODE forces it off without
-- writing it into the profile. CameraShake below is NOT forced, so it keeps reading PlayerSettings.
local SettingsApplyController = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("SettingsApplyController"))
local ItemSpawnConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("ItemSpawnConfig"))
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))

local ItemSpawnController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local IsHolding = false
local PopRemote = nil
local HitRemote = nil
local Requested = {} -- Item -> true, so one swing does not spam the remote
local Idling = {} -- Item -> { RestPivot, Entry }, driven by one shared Heartbeat
local CheckAccumulator = 0
local CHECK_INTERVAL = 0.15
local IdleClock = 0

local function GetRootPart()
	local Character = LocalPlayer.Character
	return Character and Character:FindFirstChild("HumanoidRootPart")
end

local function GetItemName(Item)
	local Prefix = ItemSpawnConfig.TagPrefix or "ItemSpawn_"
	for _, Tag in ipairs(CollectionService:GetTags(Item)) do
		if Tag:sub(1, #Prefix) == Prefix then
			return Tag:sub(#Prefix + 1)
		end
	end
	return nil
end

local function PlaySound(SoundName, Anchor, PitchVariance)
	if not SoundName or SoundName == "" then
		return
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(SoundName, true)
	if not Template or not Template:IsA("Sound") or not Anchor then
		return
	end

	-- RESOLVED DOWN TO A PART. Callers pass the spawned Model, and a Sound parented to a Model plays
	-- GLOBALLY with no falloff at all - the same trap the minecart hit in 2.2.8. That is why a lucky
	-- block being hit on one island was heard on every island in a two player test.
	if not Anchor:IsA("BasePart") then
		Anchor = Anchor:FindFirstChildWhichIsA("BasePart", true)
		if not Anchor then
			return
		end
	end

	local Sound = Template:Clone()
	Sound.Parent = Anchor

	-- And bounded even once it is positional: the imported clips sit on Roblox's default 10000 studs.
	Sound.RollOffMode = Enum.RollOffMode.InverseTapered
	Sound.RollOffMinDistance = tonumber(ItemSpawnConfig.SoundMinDistance) or 10
	Sound.RollOffMaxDistance = tonumber(ItemSpawnConfig.SoundMaxDistance) or 80

	-- Optional pitch jitter, so a sound played over and over does not read as one clip looping. The
	-- clip is 2.9s and a hit lands every 0.25s, so without this they stack audibly identical.
	local Variance = tonumber(PitchVariance) or 0
	if Variance > 0 then
		Sound.PlaybackSpeed = Sound.PlaybackSpeed * (1 + ((math.random() - 0.5) * 2 * Variance))
	end

	-- Cleanup scales with the pitch, since a slower clip genuinely runs longer.
	Debris:AddItem(Sound, math.max(Sound.TimeLength / math.max(Sound.PlaybackSpeed, 0.01), 2))
	Sound:Play()
end

-- Burst when a spawn appears, so a rare drop announces itself instead of quietly existing.
local function PlaySpawnVfx(Item)
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(ItemSpawnConfig.SpawnVfxFolderName or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(ItemSpawnConfig.SpawnVfxName or "Expand")

	-- Accepts an Attachment OR a Part. The old check demanded an Attachment, so pointing this at a
	-- Part-based effect like LootSpawn would have type-checked, returned early and shown nothing -
	-- silently, which is the failure mode that keeps costing time here.
	if not Template or not (Template:IsA("Attachment") or Template:IsA("BasePart")) then
		return
	end

	local Ok, Position = pcall(function()
		return Item:GetPivot().Position
	end)
	if not Ok then
		return
	end

	local Holder = Instance.new("Part")
	Holder.Name = "_ItemSpawnVfx"
	Holder.Size = Vector3.new(0.2, 0.2, 0.2)
	Holder.Transparency = 1
	Holder.Anchored = true
	Holder.CanCollide = false
	Holder.CanQuery = false
	Holder.CanTouch = false
	Holder.CastShadow = false
	Holder.Locked = true
	Holder.CFrame = CFrame.new(Position)

	-- A Part template becomes the holder itself, so its own attachments and offsets survive. An
	-- Attachment is parented into the plain holder as before.
	local Source = Template:Clone()
	if Source:IsA("BasePart") then
		Source.Anchored = true
		Source.CanCollide = false
		Source.CanQuery = false
		Source.CanTouch = false
		Source.CastShadow = false
		Source.Transparency = 1
		Source.CFrame = CFrame.new(Position)
		Holder:Destroy()
		Holder = Source
	else
		Source.Parent = Holder
	end

	local Emitters = {}
	local LongestLifetime = 0
	for _, Descendant in ipairs(Holder:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			Emitters[#Emitters + 1] = Descendant
			Descendant.Enabled = true
			LongestLifetime = math.max(LongestLifetime, Descendant.Lifetime.Max)
		end
	end

	if #Emitters == 0 then
		Holder:Destroy()
		return
	end

	Holder.Parent = workspace

	local ActiveSeconds = ItemSpawnConfig.SpawnVfxSeconds or 0.35
	task.delay(ActiveSeconds, function()
		for _, Emitter in ipairs(Emitters) do
			if Emitter.Parent then
				Emitter.Enabled = false
			end
		end
	end)

	Debris:AddItem(Holder, ActiveSeconds + LongestLifetime + 0.25)
end

-- Camera kick on detonation. Applied as an additive offset in RenderStepped AFTER the default camera
-- has positioned itself for the frame, so it layers on top instead of fighting for control. Decays to
-- nothing, so the camera always returns exactly where it was.
--
-- YOUR OWN ISLAND ONLY. Every client watches every spawn's attributes - that is how the burst reaches
-- the people standing around you - so an ungated kick shook the camera of every player in the server
-- each time anyone hit a lucky block, on islands they cannot even see. Measured in a two player test.
--
-- SpawnOwner is the gate rather than distance, because it is exact: these props only ever spawn on
-- their owner's plots, and only the owner may hit or pop one (see TryHit/TryPop). The player who can
-- act on it is the player who feels it. A visitor watching you smash a block still sees the burst and
-- hears it - they just do not get the kick.
--
-- The range check stays as a second condition, for the one case ownership does not cover: an untouched
-- spawn detonates on its own despawn timer, which can land while you are on the hub island with
-- nothing of yours in sight.
--
-- Item is optional: a call with no source still shakes, so this can never silently swallow a kick it
-- was not meant to gate.
local function ShakeCamera(Studs, Seconds, Item)
	local Amount = tonumber(Studs) or 0
	local Duration = tonumber(Seconds) or 0
	if Amount <= 0 or Duration <= 0 then
		return
	end

	if Item then
		if Item:GetAttribute("SpawnOwner") ~= LocalPlayer.Name then
			return
		end

		local Root = GetRootPart()
		if not Root then
			return
		end

		local Ok, Position = pcall(function()
			return Item:GetPivot().Position
		end)
		if not Ok or (Root.Position - Position).Magnitude > (tonumber(ItemSpawnConfig.ShakeRangeStuds) or 80) then
			return
		end
	end

	-- Players can turn shake off in RIVET's settings; a cosmetic flourish should never override that.
	local Ok, Enabled = pcall(function()
		return PlayerSettings.GetSetting("CameraShake")
	end)
	if Ok and Enabled == false then
		return
	end

	task.spawn(function()
		local Elapsed = 0
		local Connection

		Connection = RunService.RenderStepped:Connect(function(DeltaTime)
			Elapsed += DeltaTime

			local Camera = workspace.CurrentCamera
			if not Camera or Elapsed >= Duration then
				Connection:Disconnect()
				return
			end

			local Falloff = 1 - (Elapsed / Duration)
			local Offset = Amount * Falloff
			Camera.CFrame = Camera.CFrame * CFrame.new(
				(math.random() - 0.5) * 2 * Offset,
				(math.random() - 0.5) * 2 * Offset,
				0
			)
		end)
	end)
end

-- ONE BURST PER ITEM. Weak keys, so a removed spawn drops out on its own.
--
-- Two handlers watch Exploded on a hit-based item the local player owns - WatchHits' and WatchItem's -
-- so the OWNER got the blast twice, sound included, while everyone else got it once.
local Bursted = setmetatable({}, { __mode = "k" })

-- The explosion emitters live INSIDE the spawned model, so this enables them in place and hides the
-- rest of the model. The server leaves the item around briefly for exactly this reason.
local function PlayExplosion(Item)
	if Bursted[Item] then
		return
	end
	Bursted[Item] = true

	local ItemName = GetItemName(Item)
	local Entry = ItemName and ItemSpawnConfig.Items[ItemName]
	if not Entry then
		return
	end

	local ExplosionPart = Item:FindFirstChild(Entry.ExplosionPartName or "Bomb Explosion", true)

	-- Falls back to a SHARED copy when the item does not carry one of its own.
	--
	-- Only the Bomb model actually contains "Bomb Explosion" - the lucky block and the totem both
	-- named it in config while having no such part, so neither ever produced a burst. Parented to the
	-- item so the existing cleanup removes it with everything else.
	local Borrowed = false
	if not ExplosionPart then
		local Assets = ReplicatedStorage:FindFirstChild("Assets")
		local GameAssets = Assets and Assets:FindFirstChild("GAME")
		local Folder = GameAssets and GameAssets:FindFirstChild("FX_Assets")
		local Template = Folder and Folder:FindFirstChild("ItemExplosion")
		if Template then
			local Ok, Pivot = pcall(function()
				return Item:GetPivot()
			end)
			ExplosionPart = Template:Clone()
			ExplosionPart.Anchored = true
			ExplosionPart.CanCollide = false
			ExplosionPart.Transparency = 1
			if Ok then
				ExplosionPart.CFrame = CFrame.new(Pivot.Position)
			end
			ExplosionPart.Parent = Item
			Borrowed = true
		end
	end

	local Emitters = {}
	if ExplosionPart then
		for _, Descendant in ipairs(ExplosionPart:GetDescendants()) do
			if Descendant:IsA("ParticleEmitter") then
				Emitters[#Emitters + 1] = Descendant
				Descendant.Enabled = true
			end
		end
	end

	-- Hide the prop itself so only the blast is visible, and drop the Highlight, which would
	-- otherwise keep glowing through the effect.
	for _, Descendant in ipairs(Item:GetDescendants()) do
		if Descendant:IsA("BasePart") and Descendant ~= ExplosionPart then
			Descendant.Transparency = 1
		elseif Descendant:IsA("Highlight") then
			Descendant.Enabled = false
		end
	end

	-- Kill the ambient sparkle outright. Its emitters and Trail are NOT part of the explosion part, so
	-- without this they keep emitting over the blast and hang in the air after the bomb is gone.
	local Ambient = Item:FindFirstChild("_AmbientVfx")
	if Ambient then
		for _, Descendant in ipairs(Ambient:GetDescendants()) do
			if Descendant:IsA("ParticleEmitter") then
				Descendant.Enabled = false
			elseif Descendant:IsA("Trail") then
				Descendant.Enabled = false
			end
		end
		Ambient:Destroy()
	end

	PlaySound(Entry.SoundName, ExplosionPart or Item:FindFirstChildWhichIsA("BasePart", true))
	ShakeCamera(Entry.ShakeStuds, Entry.ShakeSeconds, Item)

	-- The item's OWN ambient emitters - the lucky block's Shine and Question Marks - are not part
	-- of the explosion part, so they keep spitting particles through the blast. Stopped here so no
	-- NEW ones appear, while the ones already in the air live out their lifetime rather than being
	-- cut off.
	for _, Descendant in ipairs(Item:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") and not (ExplosionPart and Descendant:IsDescendantOf(ExplosionPart)) then
			Descendant.Enabled = false
		elseif Descendant:IsA("Trail") then
			Descendant.Enabled = false
		end
	end

	task.delay(Entry.ExplosionSeconds or 0.4, function()
		for _, Emitter in ipairs(Emitters) do
			if Emitter.Parent then
				-- Emission stops, but whatever is already in the air keeps its full lifetime. The
				-- model has to outlive that, or the particles blink out mid-flight when it is removed.
				Emitter.Enabled = false
			end
		end
	end)
end

-- Ambient sparkle parented to the item, so a rare spawn reads as special while it waits to be found.
-- Centred on the model and made invisible so only its particles show, the same way the fruit orb works.
-- The chip burst a struck rock throws, played on a lucky block hit.
--
-- Resolved from the NODE catalog's folders rather than a copy here, so it stays the same effect a
-- rock uses if that is ever re-authored. Emitted as a one-off burst rather than enabled and disabled,
-- since a hit is an instant rather than a duration.
local function PlayHitVfx(Item, Entry)
	if not Entry or not Entry.HitVfxName then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	if not GameAssets then
		return
	end

	local Settings = ResourceNodeCatalog.Settings or {}
	local Primary = GameAssets:FindFirstChild(Settings.HitVfxFolderName or "Particles")
	local Fallback = GameAssets:FindFirstChild(Settings.HitVfxFallbackFolderName or "FX_Assets")

	local Template = (Primary and Primary:FindFirstChild(Entry.HitVfxName))
		or (Fallback and Fallback:FindFirstChild(Entry.HitVfxName))
	if not Template then
		return
	end

	local Ok, Pivot = pcall(function()
		return Item:GetPivot()
	end)
	if not Ok then
		return
	end

	local Holder = Instance.new("Part")
	Holder.Name = "_HitVfx"
	Holder.Size = Vector3.new(0.2, 0.2, 0.2)
	Holder.Transparency = 1
	Holder.Anchored = true
	Holder.CanCollide = false
	Holder.CanQuery = false
	Holder.CanTouch = false
	Holder.CastShadow = false
	Holder.Locked = true
	Holder.CFrame = CFrame.new(Pivot.Position)
	Holder.Parent = workspace

	local Longest = 0
	for _, Descendant in ipairs(Template:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			local Copy = Descendant:Clone()
			Copy.Enabled = false
			Copy.Parent = Holder
			-- Emit gives an exact count for an instant, where enabling for a window depends on the
			-- rate and can produce two or three particles or none.
			--
			-- ASKED FOR EXPLICITLY, because Emit is the one path the Particles setting cannot be
			-- enforced on from outside: ParticleEmitter:Emit(n) fires even when Enabled is false, so
			-- ParticleController's watcher has nothing to catch. A burst has to ask.
			if SettingsApplyController.GetSetting("Particles") ~= false then
				Copy:Emit(math.max(1, math.floor(Copy.Rate * (tonumber(Entry.HitVfxSeconds) or 0.15))))
			end
			Longest = math.max(Longest, Copy.Lifetime.Max)
		end
	end

	Debris:AddItem(Holder, Longest + 0.3)
end

-- A flat disc marking what the blast just cleared.
--
-- Played ON DETONATION, not while the bomb sits there. Showing it beforehand gave the range away and
-- left a large red circle under the player the whole time the bomb was waiting; as a burst it reads
-- as the shockwave instead.
local function PlayBlastRange(Item, Entry)
	if not Entry or Entry.RangeIndicatorEnabled ~= true then
		return
	end

	local Ok, Pivot = pcall(function()
		return Item:GetPivot()
	end)
	if not Ok then
		return
	end

	local Height = tonumber(Entry.RangeIndicatorHeight) or 0.5
	local Radius = tonumber(Entry.BlastRadius) or 18

	local Disc = Instance.new("Part")
	Disc.Name = "_BlastRange"
	Disc.Shape = Enum.PartType.Cylinder
	Disc.Anchored = true
	Disc.CanCollide = false
	Disc.CanQuery = false
	Disc.CanTouch = false
	Disc.CastShadow = false
	Disc.Locked = true
	Disc.Material = Enum.Material.Neon
	Disc.Color = Entry.RangeIndicatorColour or Color3.fromRGB(255, 60, 60)
	Disc.Transparency = tonumber(Entry.RangeIndicatorTransparency) or 0.55

	-- A cylinder Part runs along its X axis, so it is turned on its side to lie flat: X is the
	-- THICKNESS, Y and Z are the diameter.
	Disc.Size = Vector3.new(Height, 0.1, 0.1)

	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Exclude
	Params.FilterDescendantsInstances = { Item, Disc }
	local Hit = workspace:Raycast(Pivot.Position, Vector3.new(0, -30, 0), Params)
	local GroundY = Hit and (Hit.Position.Y + (Height / 2) + 0.05) or Pivot.Position.Y

	Disc.CFrame = CFrame.new(Pivot.Position.X, GroundY, Pivot.Position.Z) * CFrame.Angles(0, 0, math.rad(90))
	Disc.Parent = workspace

	local Seconds = tonumber(Entry.RangeIndicatorGrowSeconds) or 0.45

	-- Expands to the full radius and fades out on the same curve, so it reads as a single shockwave
	-- rather than a disc that appears and then lingers.
	TweenService:Create(Disc,
		TweenInfo.new(Seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = Vector3.new(Height, Radius * 2, Radius * 2), Transparency = 1 }):Play()

	Debris:AddItem(Disc, Seconds + 0.3)
end

local function AttachAmbientVfx(Item)
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(ItemSpawnConfig.AmbientVfxFolderName or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(ItemSpawnConfig.AmbientVfxName or "MagicOrb")
	if not Template or not Template:IsA("BasePart") then
		return
	end

	if Item:FindFirstChild("_AmbientVfx") then
		return
	end

	local Ok, Pivot = pcall(function()
		return Item:GetPivot()
	end)
	if not Ok then
		return
	end

	local Orb = Template:Clone()
	Orb.Name = "_AmbientVfx"
	Orb.Anchored = true
	Orb.CanCollide = false
	Orb.CanQuery = false
	Orb.CanTouch = false
	Orb.CastShadow = false
	Orb.Locked = true
	Orb.Transparency = 1
	-- Positioned before parenting: the item is moved with PivotTo, which is rigid, so any offset here
	-- would be carried for the item's whole life and the sparkle would orbit off to one side.
	Orb.CFrame = Pivot * CFrame.new(0, ItemSpawnConfig.AmbientVfxHeight or 0, 0)
	Orb.Parent = Item
end

-- Hover and spin, driven from ONE shared loop rather than a task per item, so several spawns cannot
-- fight over the frame budget. Client-only: the server's placement stays the authoritative position,
-- and the range checks on both sides are generous enough that a sub-stud bob cannot matter.
local function StepIdle(DeltaTime)
	IdleClock += DeltaTime

	for Item, Data in pairs(Idling) do
		if not Item.Parent or Item:GetAttribute("Exploded") then
			Idling[Item] = nil
		else
			local Entry = Data.Entry
			local Height = math.sin(IdleClock * (Entry.HoverSpeed or 2)) * (Entry.HoverStuds or 0.6)
			local Spin = math.rad(Entry.SpinDegreesPerSecond or 45) * IdleClock

			-- SWELLING HAS TO LIFT THE BLOCK, or hitting it drives it into the ground.
			--
			-- Model:ScaleTo scales about the model's PIVOT, and the lucky block's pivot is its CENTRE, so
			-- half of every growth step goes DOWNWARD. The block is seated with its base on the surface
			-- and lifted HoverBaseStuds (2.2) clear of it, but its own half height is 2.07 at scale 1 and
			-- GrowPerHit is 0.22 - so the bottom is through the floor by the fifth hit and better than two
			-- studs under it by the tenth. It sank as you hit it, which is the opposite of what a block
			-- swelling with power should do.
			--
			-- COMPENSATED HERE RATHER THAN BY MOVING THE PIVOT ON THE ASSET. The pivot is also what the
			-- spin turns about: putting it at the model's foot would make the block sweep around its own
			-- base like a door instead of turning on the spot.
			--
			-- HALF HEIGHT IS MEASURED PER UNIT OF SCALE, so it can be captured at any moment - including
			-- off a block a late-joining client first sees part grown - and stays correct afterwards.
			if not Data.HalfPerScale then
				local Ok, Size = pcall(function()
					return Item:GetExtentsSize()
				end)
				local Current = Item:GetScale()
				if Ok and Current > 0 then
					Data.HalfPerScale = (Size.Y / 2) / Current
				end
			end

			-- The spawn scale, from the attribute the server stamps, so an item authored at anything other
			-- than 1 (the bomb is 0.75) is not read as already grown.
			local BaseScale = tonumber(Item:GetAttribute("BaseScale")) or Item:GetScale()
			local GrowLift = (Data.HalfPerScale or 0) * math.max(0, Item:GetScale() - BaseScale)

			pcall(function()
				-- A decaying jolt folded INTO the hover pose rather than applied on top of it. The
				-- hover rewrites the pivot every frame, so a one-off nudge would be gone by the next.
				local Now = os.clock()
				local Wobble = CFrame.new()
				local Until = tonumber(Item:GetAttribute("WobbleUntil")) or 0
				local Span = tonumber(Item:GetAttribute("WobbleSeconds")) or 0

				if Span > 0 and Now < Until then
					-- Falls off to nothing over its span, so the block settles rather than stopping dead.
					local Falloff = (Until - Now) / Span
					local Studs = (tonumber(Item:GetAttribute("WobbleStuds")) or 0) * Falloff
					local Degrees = (tonumber(Item:GetAttribute("WobbleDegrees")) or 0) * Falloff

					Wobble = CFrame.new(
						(math.random() - 0.5) * 2 * Studs,
						(math.random() - 0.5) * 2 * Studs,
						(math.random() - 0.5) * 2 * Studs
					) * CFrame.Angles(
						math.rad((math.random() - 0.5) * 2 * Degrees),
						0,
						math.rad((math.random() - 0.5) * 2 * Degrees)
					)
				end

				Item:PivotTo(Data.RestPivot * CFrame.new(0, Height + GrowLift, 0) * CFrame.Angles(0, Spin, 0) * Wobble)
			end)
		end
	end
end

-- Grows the block a notch per hit and bursts it on the last.
--
-- Growth is RELATIVE to the scale stamped at spawn, never absolute. Model:ScaleTo sets an absolute
-- scale, so growing toward a fixed number would resize any block authored at anything other than 1 -
-- the same trap that blew bamboo up 160x on regrow.
-- Drops a totem's stages as it takes damage.
--
-- Driven off StagesGone from the server rather than counted locally, so a client cannot knock pieces
-- off early and every player watching sees the same thing.
local function WatchStages(Item, Entry)
	local Stages = Entry.Stages
	if type(Stages) ~= "table" or #Stages == 0 then
		return
	end

	local function Apply()
		local Gone = math.floor(tonumber(Item:GetAttribute("StagesGone")) or 0)

		for Index, Name in ipairs(Stages) do
			local Piece = Item:FindFirstChild(Name)
			if Piece then
				local ShouldBeGone = Index <= Gone
				local Hidden = Piece:GetAttribute("_Dropped") == true

				if ShouldBeGone and not Hidden then
					Piece:SetAttribute("_Dropped", true)

					-- Gone outright, not faded. A carved piece being chopped off should snap away on
					-- the hit that broke it; a fade reads as it dissolving, which is a different thing.
					for _, D in ipairs(Piece:IsA("BasePart") and { Piece } or Piece:GetDescendants()) do
						if D:IsA("BasePart") then
							D.Transparency = 1
							D.CanCollide = false
						end
					end

					PlaySound(Entry.HitSoundName, Item, Entry.HitSoundPitchVariance)
				end
			end
		end
	end

	Item:GetAttributeChangedSignal("StagesGone"):Connect(Apply)
	Apply()

	-- Leans away from the chopper and springs back, the way a struck tree does.
	--
	-- Rotated about the BASE, not the model centre: a totem is a post in the ground, so it should
	-- pivot at its foot rather than tipping around its middle like a floating object.
	local Rest = Item:GetPivot()
	local Leaning = false

	Item:GetAttributeChangedSignal("HitTick"):Connect(function()
		if Leaning or Item:GetAttribute("Exploded") then
			return
		end
		Leaning = true

		local Degrees = tonumber(Entry.HitLeanDegrees) or 7
		local Away = Item:GetAttribute("LastHitDir")
		if typeof(Away) ~= "Vector3" or Away.Magnitude < 0.001 then
			Away = Vector3.new(0, 0, 1)
		end

		local Axis = Vector3.yAxis:Cross(Away)
		if Axis.Magnitude < 0.001 then
			Axis = Vector3.xAxis
		end

		-- The foot of the model, so the lean hinges there.
		local Foot = Rest.Position
		for _, D in ipairs(Item:GetDescendants()) do
			if D:IsA("BasePart") then
				Foot = Vector3.new(Foot.X, math.min(Foot.Y, D.Position.Y - (D.Size.Y / 2)), Foot.Z)
			end
		end

		local Rotation = CFrame.fromAxisAngle(Axis.Unit, math.rad(Degrees))
		local Leaned = CFrame.new(Foot) * Rotation * CFrame.new(-Foot) * Rest

		local Value = Instance.new("NumberValue")
		local Connection = Value:GetPropertyChangedSignal("Value"):Connect(function()
			if Item.Parent then
				Item:PivotTo(Rest:Lerp(Leaned, Value.Value))
			end
		end)

		local LeanOut = TweenService:Create(Value, TweenInfo.new(tonumber(Entry.HitLeanSeconds) or 0.08,
			Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Value = 1 })
		LeanOut:Play()
		LeanOut.Completed:Connect(function()
			local Back = TweenService:Create(Value, TweenInfo.new(tonumber(Entry.HitSpringSeconds) or 0.28,
				Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Value = 0 })
			Back:Play()
			Back.Completed:Connect(function()
				Connection:Disconnect()
				Value:Destroy()
				if Item.Parent then
					Item:PivotTo(Rest)
				end
				Leaning = false
			end)
		end)
	end)

	-- The burst on destroy lives in WatchHits, which a staged item skips - so it is hooked here too.
	-- Driven off Exploded, so it fires however the totem was cleared.
	Item:GetAttributeChangedSignal("Exploded"):Connect(function()
		if not Item:GetAttribute("Exploded") then
			return
		end
		PlayExplosion(Item, Entry)
		PlayBlastRange(Item, Entry)
	end)
end

local function WatchHits(Item, Entry)
	local Base = tonumber(Item:GetAttribute("BaseScale")) or Item:GetScale()

	Item:GetAttributeChangedSignal("HitTick"):Connect(function()
		if Item:GetAttribute("Exploded") then
			return
		end

		local Total = tonumber(Item:GetAttribute("HitsTotal")) or 1
		local Remaining = tonumber(Item:GetAttribute("HitsRemaining")) or 0
		local Done = math.max(0, Total - Remaining)

		local Target = Base * (1 + ((tonumber(Entry.GrowPerHit) or 0.09) * Done))

		-- Tweened through a NumberValue rather than set outright, so it swells rather than snapping,
		-- the way a chopped tree reacts.
		local Value = Instance.new("NumberValue")
		Value.Value = Item:GetScale()
		local Connection = Value:GetPropertyChangedSignal("Value"):Connect(function()
			if Item.Parent then
				pcall(function()
					Item:ScaleTo(Value.Value)
				end)
			end
		end)

		local Tween = TweenService:Create(Value,
			TweenInfo.new(tonumber(Entry.HitTweenSeconds) or 0.12, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Value = Target })
		Tween:Play()
		Tween.Completed:Connect(function()
			Connection:Disconnect()
			Value:Destroy()
		end)

		PlaySound(Entry.HitSoundName, Item, Entry.HitSoundPitchVariance)
		PlayHitVfx(Item, Entry)
		ShakeCamera(Entry.HitShakeStuds, Entry.HitShakeSeconds, Item)

		-- Handed to the idle step as attributes rather than applied here, since that step owns the
		-- item's pose and would overwrite anything set directly.
		local Span = tonumber(Entry.HitWobbleSeconds) or 0.14
		Item:SetAttribute("WobbleStuds", Entry.HitWobbleStuds)
		Item:SetAttribute("WobbleDegrees", Entry.HitWobbleDegrees)
		Item:SetAttribute("WobbleSeconds", Span)
		Item:SetAttribute("WobbleUntil", os.clock() + Span)
	end)

	-- The burst is driven off Exploded, so it fires whether the block ran out of hits or was cleared
	-- some other way.
	Item:GetAttributeChangedSignal("Exploded"):Connect(function()
		if not Item:GetAttribute("Exploded") then
			return
		end
		-- THE SOUND AND THE KICK BELONG TO PlayExplosion, which plays both. Repeating them here ran the
		-- burst twice for the owner (WatchItem watches Exploded as well) and played the blast a second
		-- time anchored to the MODEL, which is the copy that had no falloff and reached the whole
		-- server. The kick's own note is kept where it belongs: pass two numbers, not the entry -
		-- passing the table made tonumber() nil and it silently did nothing every time a block burst.
		PlayExplosion(Item, Entry)
		PlayBlastRange(Item, Entry)
	end)
end

-- Items whose flight has already been played on THIS client.
--
-- FlyFrom is a server attribute and it is never cleared, so it is still on the model long after the
-- throw. Anything that makes the client look at the item again - streaming it back in, a rescan, a
-- respawn - would replay the flight.
--
-- That is not merely a repeated animation. PlayFlight reads Rest from the item's CURRENT pivot, and by
-- the second time round that pivot already includes the hover lift the first flight started. Each
-- replay therefore settles the item one lift higher than the last, and a block that streams in and out
-- a few times climbs into the sky.
--
-- Weak keys, so a destroyed item drops out on its own.
local Flown = setmetatable({}, { __mode = "k" })

-- Throws an item out of the player and up to its resting spot.
--
-- PURELY COSMETIC. The server has already placed the item at its final position, so this rewinds it to
-- the player, plays the flight, and puts it back exactly where it started. Nothing downstream sees a
-- different position, and a player who joins mid-flight sees it resting where it belongs.
--
-- Returns immediately if the item was not thrown, which is every ordinary spawn.
local function PlayFlight(Item, Entry)
	local From = Item:GetAttribute("FlyFrom")
	if typeof(From) ~= "Vector3" then
		return false
	end

	-- Once per item, per client. See the note on Flown above: the second run is what sends it upward.
	if Flown[Item] then
		return false
	end
	Flown[Item] = true

	-- Already settled and hovering, which means this client has seen it before under another guise.
	-- Flying it now would rewind a resting item and re-lift it.
	if Idling[Item] then
		return false
	end

	local Ok, Rest = pcall(function()
		return Item:GetPivot()
		end)
	if not Ok then
		return false
	end

	local Base = tonumber(Item:GetAttribute("BaseScale")) or Item:GetScale()
	local Index = tonumber(Item:GetAttribute("FlyIndex")) or 0

	-- Hidden for the stagger rather than left sitting at its destination, or the later ones are visibly
	-- already there before they are thrown.
	local Hidden = {}
	for _, Part in ipairs(Item:GetDescendants()) do
		if Part:IsA("BasePart") then
			Hidden[Part] = Part.Transparency
			Part.Transparency = 1
		end
	end

	task.spawn(function()
		task.wait(Index * 0.09)
		if not Item.Parent then
			return
		end

		-- Started tiny AT the player, at chest height so it leaves the body rather than the floor.
		local Start = CFrame.new(From + Vector3.new(0, 2, 0))
		pcall(function()
			Item:PivotTo(Start)
			Item:ScaleTo(Base * 0.15)
		end)
		for Part, Original in pairs(Hidden) do
			if Part.Parent then
				Part.Transparency = Original
			end
		end

		-- A trail off the model's own primary part, cloned from an existing asset so it matches the
		-- game's look rather than being invented here.
		local Anchor = Item.PrimaryPart or Item:FindFirstChildWhichIsA("BasePart", true)
		local Trail, A0, A1
		if Anchor then
			local Template = ReplicatedStorage.Assets.GAME.FX_Assets:FindFirstChild("MagicOrb")
			Template = Template and Template:FindFirstChildWhichIsA("Trail")
			if Template then
				A0 = Instance.new("Attachment")
				A0.Position = Vector3.new(0, 0.6, 0)
				A0.Parent = Anchor
				A1 = Instance.new("Attachment")
				A1.Position = Vector3.new(0, -0.6, 0)
				A1.Parent = Anchor
				Trail = Template:Clone()
				Trail.Attachment0 = A0
				Trail.Attachment1 = A1
				Trail.Enabled = true
				Trail.Parent = Anchor
			end
		end

		-- Arced by hand rather than tweened, because a straight line between two points on the ground
		-- reads as a slide. The lift is proportional to the distance, so a short throw does not loop.
		local Flat = (Rest.Position - Start.Position)
		local Lift = math.clamp(Vector3.new(Flat.X, 0, Flat.Z).Magnitude * 0.35, 4, 14)
		local Seconds = 0.55
		local Spin = math.random() < 0.5 and -1 or 1

		local Elapsed = 0
		while Elapsed < Seconds and Item.Parent do
			Elapsed += RunService.Heartbeat:Wait()
			local T = math.clamp(Elapsed / Seconds, 0, 1)

			local Position = Start.Position:Lerp(Rest.Position, T)
			-- sin gives 0 at both ends and 1 in the middle, so it leaves and lands on the ground.
			Position += Vector3.new(0, math.sin(T * math.pi) * Lift, 0)

			pcall(function()
				Item:PivotTo(CFrame.new(Position) * CFrame.Angles(0, T * math.pi * 2 * Spin, 0))
				-- Grown into its full size on the way, so it reads as arriving rather than appearing.
				Item:ScaleTo(Base * (0.15 + 0.85 * T))
			end)
		end

		-- Put back EXACTLY where the server left it, not where the last frame happened to land.
		if Item.Parent then
			pcall(function()
				Item:PivotTo(Rest)
				Item:ScaleTo(Base)
			end)
		end

		if Trail then
			-- Left to fade rather than cut, so the tail does not vanish mid-air.
			Trail.Enabled = false
			Debris:AddItem(Trail, 1)
			Debris:AddItem(A0, 1)
			Debris:AddItem(A1, 1)
		end

		PlaySound("Pop", Item, 0.15)

		-- Only NOW does it start hovering, or the two would fight over the pivot.
		if Item.Parent and Entry then
			local Lift2 = tonumber(Entry.HoverBaseStuds) or 0
			Idling[Item] = { RestPivot = Rest * CFrame.new(0, Lift2, 0), Entry = Entry }
		end
	end)

	return true
end

local function WatchItem(Item)
	-- GetItemName returns the NAME only, so the entry is looked up from it.
	local ItemName = GetItemName(Item)
	local Entry = ItemName and ItemSpawnConfig.Items[ItemName]
	if Entry and Entry.Interaction == "Hit" then
		-- A staged item sheds pieces instead of swelling, so it only takes one of the two.
		if type(Entry.Stages) == "table" and #Entry.Stages > 0 then
			WatchStages(Item, Entry)
		else
			WatchHits(Item, Entry)
		end
	end

	-- Hit-based items track their own damage; proximity ones do not.
	if Item:GetAttribute("SpawnOwner") ~= LocalPlayer.Name then
		return
	end

	if Item:GetAttribute("Exploded") then
		PlayExplosion(Item)
		return
	end

	PlaySpawnVfx(Item)
	AttachAmbientVfx(Item)

	-- Resting pivot captured once, so the bob and spin are always measured from where the server put
	-- it rather than drifting from its own output.
	local ItemName = GetItemName(Item)
	local Entry = ItemName and ItemSpawnConfig.Items[ItemName]
	if Entry then
		local Ok, Pivot = pcall(function()
			return Item:GetPivot()
		end)
		if Ok then
			-- Lifted off the server's resting spot so the bob never dips into the ground. The server
			-- seats the model with its base ON the surface, so bobbing around that point buried it.
			local Lift = tonumber(Entry.HoverBaseStuds) or 0

			-- A thrown item does not start hovering until it lands - PlayFlight sets this up itself when
			-- the arc finishes. Both driving the pivot at once would fight.
			if not PlayFlight(Item, Entry) then
				Idling[Item] = { RestPivot = Pivot * CFrame.new(0, Lift, 0), Entry = Entry }
			end
		end
	end

	Item:GetAttributeChangedSignal("Exploded"):Connect(function()
		if Item:GetAttribute("Exploded") then
			Idling[Item] = nil
			PlayExplosion(Item)
			-- The bomb's own shockwave. The lucky block has no RangeIndicator settings, so the
			-- same call there returns early rather than needing a separate path.
			PlayBlastRange(Item, Entry)
		end
	end)
end

-- Fires while the player holds the chop input near one of their own spawns. Deliberately shares the
-- same input as chopping, so "chop the bomb" needs no separate control.
-- Swings at a nearby lucky block.
--
-- Chopping in this game is proximity driven - TryChop auto-swings at the closest node in range rather
-- than waiting for a click - so a hit-based item works the same way: stand near it with the axe and it
-- takes damage. The server rate limits, so the interval here only has to be no slower than that.
local function TryHit()
	local Root = GetRootPart()
	if not Root or not HitRemote then
		return
	end

	local Prefix = ItemSpawnConfig.TagPrefix or "ItemSpawn_"

	for ItemName, Entry in pairs(ItemSpawnConfig.Items) do
		if Entry.Interaction == "Hit" then
			for _, Item in ipairs(CollectionService:GetTagged(Prefix .. ItemName)) do
				if Item:IsDescendantOf(workspace)
					and not Item:GetAttribute("Exploded")
					and Item:GetAttribute("SpawnOwner") == LocalPlayer.Name
				then
					local Ok, Position = pcall(function()
						return Item:GetPivot().Position
					end)

					if Ok and (Root.Position - Position).Magnitude <= (Entry.PopRange or 12) then
						HitRemote:FireServer(Item)
					end
				end
			end
		end
	end
end

local function TryPop()
	local Root = GetRootPart()
	if not Root or not PopRemote then
		return
	end

	local Prefix = ItemSpawnConfig.TagPrefix or "ItemSpawn_"

	for ItemName, Entry in pairs(ItemSpawnConfig.Items) do
		for _, Item in ipairs(CollectionService:GetTagged(Prefix .. ItemName)) do
			-- Hit-based items are struck, not walked into, so proximity never pops them.
			if Entry.Interaction ~= "Hit"
				and Item:IsDescendantOf(workspace)
				and not Requested[Item]
				and not Item:GetAttribute("Exploded")
				and Item:GetAttribute("SpawnOwner") == LocalPlayer.Name
			then
				local Ok, Position = pcall(function()
					return Item:GetPivot().Position
				end)

				if Ok and (Root.Position - Position).Magnitude <= (Entry.PopRange or 12) then
					Requested[Item] = true
					PopRemote:FireServer(Item)
				end
			end
		end
	end
end

function ItemSpawnController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if ItemSpawnConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		PopRemote = Communication:WaitForChild("GAME"):WaitForChild("ItemSpawns"):WaitForChild("PopItem")
		HitRemote = Communication:WaitForChild("GAME"):WaitForChild("ItemSpawns"):WaitForChild("HitItem")

		InputService.Start()

		local Prefix = ItemSpawnConfig.TagPrefix or "ItemSpawn_"
		for ItemName in pairs(ItemSpawnConfig.Items) do
			local Tag = Prefix .. ItemName

			for _, Item in ipairs(CollectionService:GetTagged(Tag)) do
				if Item:IsDescendantOf(workspace) then
					task.spawn(WatchItem, Item)
				end
			end

			CollectionService:GetInstanceAddedSignal(Tag):Connect(function(Item)
				task.spawn(function()
					-- Wait a frame so SpawnOwner has replicated before it is read.
					RunService.Heartbeat:Wait()
					if Item:IsDescendantOf(workspace) then
						WatchItem(Item)
					end
				end)
			end)
		end

		InputService.Clicked:Connect(function(_, WasGameProcessed)
			-- Not while placing a decoration (v3.9.463) - that click is the placement.
			if not WasGameProcessed and not game:GetService("Players").LocalPlayer:GetAttribute("DecorPlacing") then
				IsHolding = true
				TryPop()
			end
		end)

		InputService.Released:Connect(function()
			IsHolding = false
		end)

		RunService.Heartbeat:Connect(function(DeltaTime)
			StepIdle(DeltaTime)

			if not IsHolding then
				return
			end

			CheckAccumulator += DeltaTime
			if CheckAccumulator < CHECK_INTERVAL then
				return
			end
			CheckAccumulator = 0

			TryPop()
			-- On the LOOP, not the click handler. Chopping here is proximity driven, so standing near
			-- a block with the axe should damage it - it was only registering on a mouse click.
			TryHit()
		end)
	end)
end

return ItemSpawnController
