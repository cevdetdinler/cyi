-- PowerController.luau
-- Draws active powers. The server owns the timer and the felling; this only renders.
--
-- API:
--   PowerController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Debris = game:GetService("Debris")
local SoundService = game:GetService("SoundService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PowerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PowerConfig"))
local GameInventoryConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Inventory"):WaitForChild("GameInventoryConfig"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local BoostDescriptions = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("BoostDescriptions"))

-- Temporary workers each get their own cell, keyed TempWorker1, TempWorker2 and so on, so five guests
-- read as five timers rather than one. They all borrow the item's own icon.
local TEMP_WORKER_PREFIX = "TempWorker"
local TEMP_WORKER_ITEM = "PhoneAWorker"
local ResourceNodeUtils = require(Shared:WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))
-- Shared, not client RIVET. Matches how ItemSpawnController resolves it.
local PlayerSettings = require(Shared:WaitForChild("RIVET"):WaitForChild("Player"):WaitForChild("PlayerSettings"))
-- Particles is read through here, not PlayerSettings, because POTATO MODE forces it off without
-- writing it into the profile. CameraShake below is NOT forced, so it keeps reading PlayerSettings.
local SettingsApplyController = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("SettingsApplyController"))
-- For the boost countdowns. RIVET's formatter rather than a local one, so these read the same as every
-- other clock in the game - see StepTimers.
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local PlayerDataClient = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("PlayerDataClient"))

local PowerController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

-- PowerName -> { Blades = {}, ExpiresAt }
local Active = {}
local OrbitAngle = 0
local HitNodeRemote = nil

local function GetRoot()
	local Character = LocalPlayer.Character
	return Character and Character:FindFirstChild("HumanoidRootPart")
end

local function ClearPower(PowerName)
	local State = Active[PowerName]
	if not State then
		return
	end

	for _, Blade in ipairs(State.Blades) do
		if Blade.Parent then
			Blade:Destroy()
		end
	end
	Active[PowerName] = nil
end

local function SpawnBlades(PowerName, Entry)
	ClearPower(PowerName)

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Entry.AssetFolder or "ItemSpawns")
	local Template = Folder and Folder:FindFirstChild(Entry.AssetName or "Sawblades")
	if not Template then
		return
	end

	local Blades = {}
	for _ = 1, math.max(1, math.floor(tonumber(Entry.BladeCount) or 2)) do
		local Blade = Template:Clone()

		-- Scenery, not physics: anchored and non-collidable, or the blades would shove the player
		-- around and catch on terrain.
		for _, D in ipairs(Blade:GetDescendants()) do
			if D:IsA("BasePart") then
				D.Anchored = true
				D.CanCollide = false
				D.CanQuery = false
				D.CanTouch = false
			end
		end

		local Ok = pcall(function()
			Blade:ScaleTo(Blade:GetScale() * (tonumber(Entry.BladeScale) or 0.35))
		end)

		-- The looping saw sound ships inside the model, so it just needs starting.
		local Loop = Blade:FindFirstChild("SAWBLADE", true)
		if Loop and Loop:IsA("Sound") then
			Loop.Looped = true
			Loop:Play()
		end

		Blade.Parent = workspace
		Blades[#Blades + 1] = Blade
	end

	-- One-shot on the player, so the power landing is audible even before a blade is on screen.
	local Root = GetRoot()
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Entry.EquipSoundName and Sfx:FindFirstChild(Entry.EquipSoundName, true)
	if Root and Template and Template:IsA("Sound") then
		local Sound = Template:Clone()
		Sound.Parent = Root
		Debris:AddItem(Sound, math.max(Sound.TimeLength, 3))
		Sound:Play()
	end

	Active[PowerName] = { Blades = Blades, Entry = Entry }
end

-- The power timer HUD: an icon and a countdown per running power, bottom-left.
--
-- Counted down LOCALLY from the seconds the server sends, rather than the server pushing every
-- second. It only speaks on grant and on expiry, so a smooth countdown costs no extra traffic - and
-- the server remains the authority on when a power actually ends.
local TimerFrame = nil
local TimerTemplate = nil
local TimerEntries = {}

-- The frame is authored HIDDEN, so an empty countdown box does not sit in the corner all game. Nothing
-- ever turned it back on, though: cells were cloned and parented correctly, but a child of an
-- invisible frame does not draw, so no power timer rendered for ANY power.
--
-- Driven off the entry count rather than toggled at each call site, so a path that forgets to hide it
-- cannot strand an empty box on screen.
-- FORWARD DECLARED. SetTimer and SetStaticBadge both call this and both sit above its definition, and
-- a plain local would be nil at those call sites rather than erroring - the hints would simply never
-- appear, silently.
local BindHint

local function UpdateTimerFrameVisibility()
	if not TimerFrame then
		return
	end

	TimerFrame.Visible = next(TimerEntries) ~= nil
end

local function BindTimers()
	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local GameUI = PlayerGui:WaitForChild("GameUI", 15)
	TimerFrame = GameUI and GameUI:FindFirstChild("PowerTimers")
	TimerTemplate = TimerFrame and TimerFrame:FindFirstChild("EntryTemplate")

	-- Cleared on a rebind: a fresh GameUI means every entry we held points at a destroyed instance.
	TimerEntries = {}
	UpdateTimerFrameVisibility()
end

-- PowerName is the CELL KEY - a power, an effect, a temporary worker, or an effect FAMILY. IconKey
-- names the power whose artwork it should wear, which differs from the key only for a family cell:
-- the Strength pool wears the III bottle while the III tier runs and swaps to the I bottle when it
-- hands over.
local function SetTimer(PowerName, Seconds, IconKey)
	if not TimerFrame or not TimerTemplate then
		return
	end

	local Entry = TimerEntries[PowerName]

	if Seconds <= 0 then
		if Entry and Entry.Cell.Parent then
			Entry.Cell:Destroy()
		end
		TimerEntries[PowerName] = nil
		UpdateTimerFrameVisibility()
		return
	end

	if not Entry or not Entry.Cell.Parent then
		local Cell = TimerTemplate:Clone()
		Cell.Name = PowerName
		Cell.Visible = true
		-- Floored: LayoutOrder is an integer property and os.clock() is a float.
		Cell.LayoutOrder = math.floor(os.clock() % 100000)

		Cell.Parent = TimerFrame
		Entry = { Cell = Cell }
		TimerEntries[PowerName] = Entry
		UpdateTimerFrameVisibility()
	end

	-- Rebound on every update, not just on creation: a family cell outlives the tier that made it and
	-- its wording should follow its artwork.
	BindHint(Entry.Cell, PowerName, IconKey)

	-- Powers, EFFECTS, effect FAMILIES and temporary workers all show here.
	--
	-- Powers carry an Icon in PowerConfig, effects carry one in GameInventoryConfig, families carry a
	-- fallback in PowerConfig.Families, and a temporary worker is none of those - it is a roster entry
	-- with an expiry. Its key is prefixed so several can be on the bar at once, one per guest, and they
	-- all borrow the Phone-A-Worker icon.
	--
	-- Applied on EVERY update rather than only when the cell is built, because a family cell outlives
	-- the tier it was created for and has to change artwork when one hands over to the next.
	local Config = PowerConfig.Powers[IconKey]
		or PowerConfig.Powers[PowerName]
		or GameInventoryConfig.Effects[PowerName]
		or (PowerConfig.Families and PowerConfig.Families[PowerName])
	local Icon = Entry.Cell:FindFirstChild("Icon")
	if Icon then
		if Config and Config.Icon then
			Icon.Image = Config.Icon
		elseif PowerName:sub(1, #TEMP_WORKER_PREFIX) == TEMP_WORKER_PREFIX then
			local WorkerItem = ItemCatalog.Items[TEMP_WORKER_ITEM]
			Icon.Image = (WorkerItem and WorkerItem.Image) or ""
		end
	end

	-- Stored as an absolute end time, so the countdown cannot drift from repeated additions.
	Entry.ExpiresAt = os.clock() + Seconds
end

-- A cell with no countdown, showing a fixed label instead of a clock.
--
-- The friend boost uses this: it has no duration, so it shows "5%" and stays until the number changes
-- or reaches zero. Marked Static so StepTimers leaves it alone rather than expiring it on the first
-- frame for having no ExpiresAt.
--
-- Passing nil or an empty label removes the cell, the same way a zero duration does.
function PowerController.SetStaticBadge(Key, IconAsset, LabelText)
	if not TimerFrame or not TimerTemplate then
		return
	end

	local Entry = TimerEntries[Key]

	if LabelText == nil or LabelText == "" then
		if Entry and Entry.Cell.Parent then
			Entry.Cell:Destroy()
		end
		TimerEntries[Key] = nil
		UpdateTimerFrameVisibility()
		return
	end

	if not Entry or not Entry.Cell.Parent then
		local Cell = TimerTemplate:Clone()
		Cell.Name = Key
		Cell.Visible = true
		-- Sorted to the FRONT, ahead of the timed cells: it is the one that does not move, so it should
		-- not shuffle position every time a potion starts or ends beside it.
		Cell.LayoutOrder = -1
		Cell.Parent = TimerFrame
		Entry = { Cell = Cell, Static = true }
		TimerEntries[Key] = Entry
		UpdateTimerFrameVisibility()
	end

	Entry.Static = true

	local Icon = Entry.Cell:FindFirstChild("Icon")
	if Icon and IconAsset and IconAsset ~= "" then
		Icon.Image = IconAsset
	end

	local Label = Entry.Cell:FindFirstChild("Time")
	if Label then
		Label.Text = LabelText
	end

	BindHint(Entry.Cell, Key, Key)
end

-- A COUNTDOWN CELL FOR SOMETHING THAT IS NOT A POWER OR EFFECT (v3.9.349) - the Happy pet boost first. Its
-- icon is passed in rather than looked up in PowerConfig; its hover text comes from BoostDescriptions by Key
-- like every other cell. Seconds <= 0 removes it.
function PowerController.SetCustomTimer(Key, Seconds, IconAsset)
	SetTimer(Key, Seconds, Key)
	local Entry = TimerEntries[Key]
	local Icon = Entry and Entry.Cell:FindFirstChild("Icon")
	if Icon and IconAsset and IconAsset ~= "" then
		Icon.Image = IconAsset
	end
end

-- Gives a boost cell its hover description.
--
-- Bound on the cell rather than looked up on hover, because a cell outlives the value that created it:
-- a family cell swaps artwork as tiers hand over, and rebinding on every update keeps the words in
-- step with the icon.
function BindHint(Cell, Key, IconKey)
	local Ok = pcall(function()
		local Hint = require(script.Parent.Parent:WaitForChild("Inventory")
			:WaitForChild("InventoryHintController"))
		if not Hint.BindText then
			return
		end

		local Text = BoostDescriptions.Get(Key) or BoostDescriptions.Get(IconKey)
		if not Text then
			return
		end

		-- The player-facing name, preferring an override for a boost whose internal name is not what
		-- the thing is called - PollinationBoost is a Honey Potion.
		local Config = PowerConfig.Powers[IconKey]
			or PowerConfig.Powers[Key]
			or GameInventoryConfig.Effects[Key]
			or (PowerConfig.Families and PowerConfig.Families[Key])
		local Title = (BoostDescriptions.Titles or {})[Key]
			or (Config and Config.DisplayName)
			or Key

		Hint.BindText(Cell, Title, Text)
	end)

	return Ok
end

local function StepTimers()
	local Now = os.clock()
	local Removed = false

	for PowerName, Entry in pairs(TimerEntries) do
		if not Entry.Cell.Parent then
			TimerEntries[PowerName] = nil
			Removed = true
		else
			local Remaining = (Entry.ExpiresAt or 0) - Now

			-- A STATIC cell has no expiry and is not counted down. The friend boost is the first of
			-- these: it lasts as long as the people do, so it shows a percentage instead of a clock and
			-- must not be destroyed the moment this loop finds no time left on it.
			if Entry.Static then
				-- nothing to tick
			elseif Remaining <= 0 then
				-- Removed locally when it runs out. The server's own expiry push will arrive too, and
				-- finds nothing left to remove.
				Entry.Cell:Destroy()
				TimerEntries[PowerName] = nil
				Removed = true
			else
				local Label = Entry.Cell:FindFirstChild("Time")
				if Label then
					-- A CLOCK, NOT A COUNT OF SECONDS (v3.9.72, Marc's call).
					--
					-- This used to be `math.ceil(Remaining) .. "s"`, so an hour-long boost read "3600s" and
					-- a day-long one "86400s" - a number nobody can convert at a glance.
					--
					-- SmartTimeFormat scales the shape to the length instead of padding every boost out to
					-- days it will never reach:
					--   under an hour   MM:SS           90s    -> 01:30
					--   under a day     HH:MM:SS        5400s  -> 01:30:00
					--   a day or more   DD:HH:MM:SS     90061s -> 01:01:01:01
					--
					-- RIVET's shared formatter rather than one written here, so a boost clock and every
					-- other countdown in the game cannot drift apart in style.
					--
					-- Ceiling kept: a boost with 0.4s left should read 1 second remaining, not 0.
					local Ok, Text = pcall(ValueFormatUtils.SmartTimeFormat, math.max(1, math.ceil(Remaining)))
					Label.Text = (Ok and Text) and tostring(Text)
						or (math.max(1, math.ceil(Remaining)) .. "s")
				end
			end
		end
	end

	-- Only when the set actually changed, rather than every frame.
	if Removed then
		UpdateTimerFrameVisibility()
	end
end

-- An effect worn by the player for the duration of a power.
--
-- Welded to HumanoidRootPart rather than CFramed each frame: the asset carries its own client Script
-- that orbits its attachments, and fighting that every frame would stutter. A weld lets it ride along
-- and animate itself.
local WornVfx = {}

local function ClearWornVfx(PowerName)
	local Worn = WornVfx[PowerName]
	if Worn and Worn.Parent then
		Worn:Destroy()
	end
	WornVfx[PowerName] = nil
end

local function WearVfx(PowerName, Entry)
	ClearWornVfx(PowerName)

	if not Entry.CharacterVfxName then
		return
	end

	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Entry.CharacterVfxFolder or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(Entry.CharacterVfxName)
	if not Template then
		return
	end

	local Effect = Template:Clone()
	if Effect:IsA("BasePart") then
		-- PARTS INSIDE THE EFFECT RIDE ALONG TOO (v3.9.568). Solar carries a second, flat Part of emitters under
		-- its root part; left alone it kept the template's world position, stayed collidable and unwelded, and
		-- would have fallen or shoved the player. Each keeps its authored offset from the root part.
		local Inner = {}
		for _, Descendant in ipairs(Effect:GetDescendants()) do
			if Descendant:IsA("BasePart") then
				table.insert(Inner, { Part = Descendant, Offset = Effect.CFrame:ToObjectSpace(Descendant.CFrame) })
			end
		end

		Effect.Anchored = false
		Effect.CanCollide = false
		Effect.CanQuery = false
		Effect.CanTouch = false
		Effect.Massless = true
		Effect.Transparency = 1
		Effect.CFrame = Root.CFrame

		local Weld = Instance.new("WeldConstraint")
		Weld.Part0 = Effect
		Weld.Part1 = Root
		Weld.Parent = Effect

		for _, Item in ipairs(Inner) do
			local Part = Item.Part
			Part.Anchored = false
			Part.CanCollide = false
			Part.CanQuery = false
			Part.CanTouch = false
			Part.Massless = true
			Part.CFrame = Effect.CFrame * Item.Offset
			local InnerWeld = Instance.new("WeldConstraint")
			InnerWeld.Part0 = Part
			InnerWeld.Part1 = Effect
			InnerWeld.Parent = Part
		end
	end

	-- The Particles setting (GAME v3.9.17). The worn effect is a purely cosmetic emitter riding the
	-- character for the length of a power; the power itself still works, and the timer in the HUD
	-- still says it is running.
	--
	-- Discarded HERE rather than refused earlier so the two construction paths above keep one shape,
	-- and destroyed rather than simply left unparented so nothing is leaked.
	--
	-- Compared against false, not falsy: nil is "profile not loaded", not "turned off".
	if SettingsApplyController.GetSetting("Particles") == false then
		Effect:Destroy()
		return
	end

	-- Parented to the CHARACTER, so it is removed automatically on death without extra bookkeeping.
	Effect.Parent = Character
	WornVfx[PowerName] = Effect
end

-- A brief camera rumble.
--
-- Mirrors ItemSpawnController's, including the RIVET CameraShake setting check - a cosmetic flourish
-- must never override a player who has turned shake off.
local function ShakeCamera(Studs, Seconds)
	local Amount = tonumber(Studs) or 0
	local Duration = tonumber(Seconds) or 0
	if Amount <= 0 or Duration <= 0 then
		return
	end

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

-- The quake rumble, played on the PLAYER rather than a plane.
--
-- A plane only lives 1.6s and there are dozens over a run; hanging the sound on one would cut it off
-- and stack copies. On the player it follows them and is replaced cleanly each cadence.
local function PlayQuakeSound(Entry)
	local Root = GetRoot()
	if not Root then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Entry.AssetFolder or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(Entry.AssetName or "Earthquake")
	local Source = Template and Template:FindFirstChildWhichIsA("Sound", true)
	if not Source then
		return
	end

	local Sound = Source:Clone()
	Sound.Parent = Root
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 3))
	Sound:Play()
end

-- Picks a live node near the player for a rocket to fly at.
--
-- Walks the player's own plot rather than every node in the world, the same way the server's felling
-- does, so a busy server does not make this scale badly.
--
-- ONLY NODES THE PLAYER CAN ACTUALLY BREAK. The server refuses a chop on anything above the player's
-- tool tier, and it is right to - but the rocket had already picked its target by then, so a volley
-- would sail across the plot into a bamboo stand and sit there doing nothing, over and over, for the
-- full twenty seconds. Nothing was broken; the power just looked broken. Asked of the same shared
-- helper the server's own gate uses, so the two cannot disagree about what is choppable.
-- Trees a rocket is already flying at (v3.9.406). Each rocket now FELLS what it hits, so a second rocket
-- launched at the same tree mid-flight would land on a stump and do nothing - the "shoots at trees but
-- nothing happens" Marc reported. Claimed at launch, released on impact.
local RocketTargeted = setmetatable({}, { __mode = "k" })

local function PickRocketTarget(Reach)
	local Root = GetRoot()
	if not Root then
		return nil
	end

	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	local LandFolder = Plot and Plot:FindFirstChild("Land")
	if not LandFolder then
		return nil
	end

	local Candidates = {}
	for _, Descendant in ipairs(LandFolder:GetDescendants()) do
		if Descendant:IsA("Model") then
			local NodeName = ResourceNodeUtils.GetNodeNameFromInstance(Descendant)
			if NodeName and ResourceNodeUtils.IsInteractive(NodeName)
				and ResourceNodeUtils.CanPlayerBreak(LocalPlayer, NodeName)
				and ResourceNodeUtils.IsLiveNodeInstance(Descendant) then
				-- Skip anything already felled. A stump at the final state cannot be chopped further,
				-- so firing at one wastes the rocket and looks like the shot did nothing.
				local MaxState = ResourceNodeUtils.GetMaxState()
				local CurrentState = tonumber(Descendant:GetAttribute("ResourceState")) or 0

				if CurrentState < MaxState and not RocketTargeted[Descendant] then
					local Ok, Position = pcall(function()
						return Descendant:GetPivot().Position
					end)
					if Ok and (Position - Root.Position).Magnitude <= Reach then
						-- The NODE is carried, not just its position, so the rocket can report exactly
						-- what it hit and that tree is the one that falls.
						Candidates[#Candidates + 1] = { Node = Descendant, Position = Position }
					end
				end
			end
		end
	end

	if #Candidates == 0 then
		return nil
	end

	-- Random rather than nearest, so a volley peppers a patch instead of hammering one tree.
	return Candidates[math.random(1, #Candidates)]
end

-- The burst where a rocket lands.
local function PlayRocketExplosion(Entry, Position, SoundTemplate)
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Entry.ExplosionFolder or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(Entry.ExplosionName or "SmallExplosion")
	if not Template then
		return
	end

	local Burst = Template:Clone()
	if Burst:IsA("BasePart") then
		Burst.Anchored = true
		Burst.CanCollide = false
		Burst.CanQuery = false
		Burst.CanTouch = false
		Burst.CFrame = CFrame.new(Position)
	end

	local Longest = 0
	for _, D in ipairs(Burst:GetDescendants()) do
		if D:IsA("ParticleEmitter") then
			D.Enabled = true
			Longest = math.max(Longest, D.Lifetime.Max)
		end
	end

	Burst.Parent = workspace

	-- The rocket's own Explode clip, played at the impact rather than back on the player.
	if SoundTemplate then
		local Sound = SoundTemplate:Clone()
		Sound.Parent = Burst
		-- Bounded like every other world sound. These blades and rockets are LOCAL instances, so this
		-- was never heard on anyone else's island - but on the default 10000 stud rolloff it was heard
		-- at full volume from the other side of the map by the player who owns it, which reads as the
		-- same bug.
		Sound.RollOffMode = Enum.RollOffMode.InverseTapered
		Sound.RollOffMinDistance = tonumber(Entry.SoundMinDistance) or 10
		Sound.RollOffMaxDistance = tonumber(Entry.SoundMaxDistance) or 80
		Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
		Sound:Play()
	end

	-- Emission stops before removal so the tail finishes rather than blinking out.
	task.delay(tonumber(Entry.ExplosionSeconds) or 0.3, function()
		for _, D in ipairs(Burst:GetDescendants()) do
			if D:IsA("ParticleEmitter") then
				D.Enabled = false
			end
		end
		Debris:AddItem(Burst, Longest + 0.3)
	end)
end

-- Fires one rocket on an arc at a nearby node.
--
-- The flight is purely visual: the server is already clearing on its own timer, so a rocket that
-- misses or lands late changes nothing. That keeps the two independent - no per-rocket round trip.
local function FireRocket(Entry)
	local Root = GetRoot()
	if not Root then
		return
	end

	local Chosen = PickRocketTarget(tonumber(Entry.ReachStuds) or 50)
	if not Chosen then
		return
	end

	local Target = Chosen.Position
	RocketTargeted[Chosen.Node] = true

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Entry.AssetFolder or "ItemSpawns")
	local Template = Folder and Folder:FindFirstChild(Entry.AssetName or "Rocket")
	if not Template then
		return
	end

	local Rocket = Template:Clone()
	for _, D in ipairs(Rocket:GetDescendants()) do
		if D:IsA("BasePart") then
			D.Anchored = true
			D.CanCollide = false
			D.CanQuery = false
			D.CanTouch = false
		end
	end

	-- The Explode clip travels WITH the rocket and is handed to the burst on impact, so it is not
	-- looked up again and cannot go missing if the asset is re-authored.
	local ExplodeTemplate = Rocket:FindFirstChild("Explode", true)
	if ExplodeTemplate then
		ExplodeTemplate = ExplodeTemplate:Clone()
	end

	local Start = Root.Position + Vector3.new(0, tonumber(Entry.LaunchHeightStuds) or 3, 0)
	-- Launched already pointing along its arc, so it does not snap orientation on the first frame.
	local FirstAhead = Start:Lerp(Target, 0.05)
	Rocket:PivotTo(CFrame.lookAt(Start, FirstAhead + Vector3.new(0, 2, 0)) * CFrame.Angles(math.rad(-90), 0, 0))
	Rocket.Parent = workspace

	local Shoot = Rocket:FindFirstChild("Shoot", true)
	if Shoot and Shoot:IsA("Sound") then
		Shoot:Play()
	end

	local Flight = tonumber(Entry.FlightSeconds) or 0.45
	local Distance = (Target - Start).Magnitude
	-- Arc scales with distance, so a long shot lobs higher rather than every rocket humping the same
	-- fixed amount regardless of range.
	local Peak = Distance * (tonumber(Entry.ArcHeightRatio) or 0.35)

	task.spawn(function()
		local Elapsed = 0

		while Elapsed < Flight and Rocket.Parent do
			local Delta = RunService.Heartbeat:Wait()
			Elapsed += Delta

			local Alpha = math.min(1, Elapsed / Flight)
			local Flat = Start:Lerp(Target, Alpha)
			-- sin gives 0 at both ends and 1 at the middle, which is the arc.
			local Height = math.sin(Alpha * math.pi) * Peak
			local Position = Flat + Vector3.new(0, Height, 0)

			-- Points where it is GOING, sampled a moment ahead, so it noses over at the top rather
			-- than flying flat the whole way.
			local AheadAlpha = math.min(1, Alpha + 0.05)
			local Ahead = Start:Lerp(Target, AheadAlpha) + Vector3.new(0, math.sin(AheadAlpha * math.pi) * Peak, 0)

			if (Ahead - Position).Magnitude > 0.01 then
				-- Tipped 90 degrees so the model's OWN axis lines up with the flight.
				--
				-- The mesh is 2.39 tall on Y and under 0.8 on X and Z, so its nose points UP in model
				-- space. CFrame.lookAt aims the Z axis, which left the rocket broadside to its own
				-- path - roughly facing the target but never rotating into the arc.
				Rocket:PivotTo(CFrame.lookAt(Position, Ahead) * CFrame.Angles(math.rad(-90), 0, 0))
			else
				Rocket:PivotTo(CFrame.new(Position))
			end
		end

		if Rocket.Parent then
			PlayRocketExplosion(Entry, Target, ExplodeTemplate)

			-- The server fells THIS node, so the tree that drops is the one that was hit. It
			-- re-checks ownership, range and that the power is still up rather than trusting this.
			if HitNodeRemote and Chosen.Node and Chosen.Node.Parent then
				HitNodeRemote:FireServer(Chosen.Node, "Rockets")
			end

			Rocket:Destroy()
		end
		-- Released whether or not it landed, so a rocket lost mid-flight cannot fence a tree off for good.
		RocketTargeted[Chosen.Node] = nil
	end)
end

-- LIVE QUAKE PLANES, EACH REMEMBERED BY ITS OFFSET FROM THE PLAYER RATHER THAN BY A WORLD POSITION.
--
-- Dropping them on a cadence was only half a fix (v2.7.0). A plane was still ANCHORED WHERE IT LANDED
-- and lived 1.6 seconds, so at a walk speed of 16 studs/s it ended up some 25 studs behind the player
-- by the time it faded - while felling is a 20 stud ring measured from where the player is NOW. The
-- cracks trailed behind and the damage happened ahead. Marc reported the two being out of step.
--
-- Keyed by the plane and holding a flat offset - a Vector3 with a zero Y, so it adds straight onto a
-- world position - and the whole scatter travels with the character, putting the effect where the
-- damage is actually being done.
local QuakePlanes = {}
-- The same planes in spawn order, so the OLDEST can be retired when the cap is reached. A dictionary
-- alone has no order to retire by.
local QuakeOrder = {}

-- Reused rather than rebuilt per plane per frame. Minor next to the rendering cost - it measured
-- 0.221 ms across fourteen planes, about 2% of the quake's total - but it is an allocation on every
-- plane on every frame for no reason.
local QuakeRayParams = RaycastParams.new()
QuakeRayParams.FilterType = Enum.RaycastFilterType.Exclude

local function RetireQuakePlane(Plane)
	QuakePlanes[Plane] = nil
	for Index, Existing in ipairs(QuakeOrder) do
		if Existing == Plane then
			table.remove(QuakeOrder, Index)
			break
		end
	end
	if Plane.Parent then
		Plane:Destroy()
	end
end

-- Puts one plane at its offset from the player, on the ground.
--
-- RE-RAYCAST EVERY TIME rather than keeping the height it spawned at: the plane is moving now, and a
-- fixed Y would sink it into a rise or leave it hanging over a dip as the player runs across the
-- island. Quake planes are CanQuery false, so they cannot catch each other - only the character has to
-- be filtered out.
local function PoseQuakePlane(Plane, Offset, Root)
	local X = Root.Position.X + Offset.X
	local Z = Root.Position.Z + Offset.Z

	QuakeRayParams.FilterDescendantsInstances = { Root.Parent }

	local Hit = workspace:Raycast(Vector3.new(X, Root.Position.Y + 5, Z), Vector3.new(0, -40, 0), QuakeRayParams)
	local GroundY = Hit and Hit.Position.Y or (Root.Position.Y - 3)

	Plane:PivotTo(CFrame.new(X, GroundY + 0.1, Z))
end

-- Walked once per frame from Step, OUTSIDE the active-power loop on purpose: a plane outlives the
-- power by its own fade, and a quake that stopped tracking the moment the timer ran out would snap
-- back to trailing for its last second.
local function FollowQuakePlanes()
	if next(QuakePlanes) == nil then
		return
	end

	local Root = GetRoot()

	for Plane, Offset in pairs(QuakePlanes) do
		if not Plane.Parent then
			-- Debris got it. This is the only place the registry is pruned, so nothing has to remember to.
			QuakePlanes[Plane] = nil
			for Index, Existing in ipairs(QuakeOrder) do
				if Existing == Plane then
					table.remove(QuakeOrder, Index)
					break
				end
			end
		elseif Root then
			PoseQuakePlane(Plane, Offset, Root)
		end
	end
end

-- One burst of ground planes at wherever the player is standing right now.
--
-- Dropped repeatedly rather than placed once: a quake that stays where it started is left behind the
-- moment the player walks off, which is exactly what it looked like. Each plane cleans itself up on
-- its own timer, so bursts overlap into a continuous rumble as the player moves.
local function DropQuakeBurst(Entry)
	local Root = GetRoot()
	if not Root then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Entry.AssetFolder or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(Entry.AssetName or "Earthquake")
	if not Template then
		return
	end

	-- THE PARTICLES SETTING, honoured here as WearVfx already honours it (v3.9.90).
	--
	-- This is the one power that measurably costs frames - 28% on a PC playtest - and it is entirely
	-- overdraw, so a player who has turned particles off was paying the whole bill for an effect they
	-- asked not to see. The quake itself still runs: the server fells nodes on its own timer and the
	-- HUD still counts down. Only the ground planes are skipped.
	--
	-- Compared against false, not falsy: nil is "profile not loaded", not "turned off".
	if SettingsApplyController.GetSetting("Particles") == false then
		return
	end

	local Count = math.max(1, math.floor(tonumber(Entry.EffectCount) or 2))
	local Spread = tonumber(Entry.EffectSpreadStuds) or 7
	local Life = tonumber(Entry.EffectLifeSeconds) or 1.2
	local MaxLive = math.max(1, math.floor(tonumber(Entry.MaxLivePlanes) or 8))

	for _ = 1, Count do
		local Plane = Template:Clone()

		for _, D in ipairs(Plane:GetDescendants()) do
			if D:IsA("BasePart") then
				D.Anchored = true
				D.CanCollide = false
				D.CanQuery = false
				D.CanTouch = false
			end
		end
		if Plane:IsA("BasePart") then
			Plane.Anchored = true
			Plane.CanCollide = false
			Plane.CanQuery = false
			Plane.CanTouch = false
		end

		-- Scattered around the player rather than centred, so successive bursts do not stack in one
		-- spot while they stand still. KEPT AS AN OFFSET, not baked into a world position: the offset is
		-- what lets the plane travel with the player for the rest of its life.
		local Angle = math.random() * math.pi * 2
		local Distance = Spread * math.random()
		local Offset = Vector3.new(math.cos(Angle) * Distance, 0, math.sin(Angle) * Distance)

		-- ROOM MADE BEFORE THE NEW ONE LANDS, oldest first. Without a ceiling the plane count is only
		-- ever an average of two config numbers, and a retune upward silently re-creates the frame
		-- drop this version measured.
		while #QuakeOrder >= MaxLive do
			RetireQuakePlane(QuakeOrder[1])
		end

		QuakePlanes[Plane] = Offset
		QuakeOrder[#QuakeOrder + 1] = Plane
		PoseQuakePlane(Plane, Offset, Root)

		pcall(function()
			Plane:ScaleTo(Plane:GetScale() * (tonumber(Entry.EffectScale) or 0.8))
		end)

		local Longest = 0
		for _, D in ipairs(Plane:GetDescendants()) do
			if D:IsA("ParticleEmitter") then
				D.Enabled = true
				Longest = math.max(Longest, D.Lifetime.Max)
			elseif D:IsA("Sound") then
				-- The sound is handled centrally on its own cadence; a copy per plane would stack
				-- dozens of overlapping clips across a ten second run.
				D:Destroy()
			end
		end

		Plane.Parent = workspace

		-- Emission stops before removal, so the last particles finish rather than blinking out.
		task.delay(Life, function()
			for _, D in ipairs(Plane:GetDescendants()) do
				if D:IsA("ParticleEmitter") then
					D.Enabled = false
				end
			end
			Debris:AddItem(Plane, Longest + 0.3)
		end)
	end
end

-- Starts the rocket barrage. Step does the firing; nothing is spawned up front.
local function StartRockets(PowerName, Entry)
	ClearPower(PowerName)
	Active[PowerName] = { Blades = {}, Entry = Entry, IsRockets = true, NextFire = 0 }
end

-- Starts the quake. The planes are dropped by Step as the player moves, not here.
local function SpawnQuake(PowerName, Entry)
	ClearPower(PowerName)
	Active[PowerName] = { Blades = {}, Entry = Entry, IsQuake = true, NextShake = 0, NextBurst = 0, NextSound = 0 }
end

local function Step(DeltaTime)
	local Root = GetRoot()

	-- Before the power loop, and not inside it: these outlive the power they came from.
	FollowQuakePlanes()

	for PowerName, State in pairs(Active) do
		local Entry = State.Entry
		local Count = #State.Blades

		-- Rockets fire on a cadence and fly themselves; nothing to pose here.
		if State.IsRockets then
			local Now = os.clock()
			if Now >= (State.NextFire or 0) then
				State.NextFire = Now + (tonumber(Entry.FireIntervalSeconds) or 0.18)
				FireRocket(Entry)
			end
			continue
		end

		-- A quake FOLLOWS the player: bursts are dropped wherever they are, on a cadence, rather
		-- than placed once. It has no orbit to step.
		if State.IsQuake then
			local Now = os.clock()

			if Now >= (State.NextBurst or 0) then
				State.NextBurst = Now + (tonumber(Entry.EffectIntervalSeconds) or 0.55)
				DropQuakeBurst(Entry)
			end

			-- Played centrally on its own cadence rather than per plane, so a ten second run does not
			-- stack dozens of copies of a 2s clip.
			if Now >= (State.NextSound or 0) then
				State.NextSound = Now + (tonumber(Entry.SoundIntervalSeconds) or 2)
				PlayQuakeSound(Entry)
			end

			if Now >= (State.NextShake or 0) then
				State.NextShake = Now + (tonumber(Entry.ShakeSeconds) or 0.25)
				ShakeCamera(Entry.ShakeStuds, Entry.ShakeSeconds)
			end

			continue
		end

		if not Root or Count == 0 then
			return
		end

		OrbitAngle += math.rad(tonumber(Entry.OrbitDegreesPerSecond) or 220) * DeltaTime
		local Spin = math.rad(tonumber(Entry.SpinDegreesPerSecond) or 720) * os.clock()
		local Radius = tonumber(Entry.OrbitStuds) or 3
		local Height = tonumber(Entry.OrbitHeightStuds) or 2.5

		for Index, Blade in ipairs(State.Blades) do
			if Blade.Parent then
				-- Evenly spaced around the circle, so two blades sit opposite each other.
				local Offset = OrbitAngle + ((Index - 1) * (math.pi * 2 / Count))
				local Position = Root.Position + Vector3.new(math.cos(Offset) * Radius, Height, math.sin(Offset) * Radius)

				-- Lying FLAT, face up, spinning about the vertical.
				--
				-- Both previous attempts stood the disc on edge - outward read as a wheel rolling,
				-- tangential read as upright and slicing. Rotating -90 degrees about X lays the mesh
				-- horizontal, which puts its own Z axis vertical, so spinning about local Z turns it
				-- flat like a blade on a table.
				Blade:PivotTo(CFrame.new(Position)
					* CFrame.Angles(-math.pi / 2, 0, 0)
					* CFrame.Angles(0, 0, Spin))
			end
		end
	end
end

function PowerController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Remote = Communication:WaitForChild("GAME"):WaitForChild("Powers"):WaitForChild("PowerState")
		HitNodeRemote = Communication:WaitForChild("GAME"):WaitForChild("Powers"):WaitForChild("PowerHitNode")

		BindTimers()

		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		PlayerGui.ChildAdded:Connect(function(Child)
			-- A fresh GameUI on respawn: every held entry points at a destroyed instance.
			if Child.Name == "GameUI" then
				task.defer(BindTimers)
			end
		end)

		-- TIMED EFFECTS, watched rather than pushed.
	--
	-- Powers are announced on a remote; effects live in the replicated GameInventoryState and nothing
	-- announces them. Reading that key is what puts a potion on the HUD at all - and it means a
	-- rejoin mid-effect shows the remaining time rather than nothing.
	do
		local function SyncEffects(State)
			local Active = type(State) == "table" and State.ActiveEffects or nil
			if type(Active) ~= "table" then
				return
			end

			for EffectId, EffectState in pairs(Active) do
				local Remaining = tonumber(type(EffectState) == "table" and EffectState.Remaining or EffectState)
				if Remaining and GameInventoryConfig.Effects[EffectId] then
					-- Only effects with an icon get a cell; one without would draw an empty square.
					if GameInventoryConfig.Effects[EffectId].Icon then
						SetTimer(EffectId, Remaining)
					end
				end
			end
		end

		task.spawn(function()
			local Ok, Value = pcall(function()
				return PlayerDataClient.Get("GameInventoryState")
			end)
			if Ok then
				SyncEffects(Value)
			end
		end)

		pcall(function()
			PlayerDataClient.BindToUpdate("GameInventoryState"):Connect(SyncEffects)
		end)
	end

	Remote.OnClientEvent:Connect(function(PowerName, Seconds, IconKey)
			local Entry = PowerConfig.Powers[PowerName]

			-- NOT EVERY TIMER IS A POWER, and this guard used to insist it was.
			--
			-- An effect FAMILY is keyed on the family name and a temporary worker on TempWorker<n>, and
			-- neither is in PowerConfig.Powers - so both were dropped here and never reached the bar at
			-- all. The Phone-A-Worker guest timer WorkerService has been pushing all along has never
			-- once been drawn.
			local IsFamily = PowerConfig.Families ~= nil and PowerConfig.Families[PowerName] ~= nil
			local IsGuest = PowerName:sub(1, #TEMP_WORKER_PREFIX) == TEMP_WORKER_PREFIX
			if not Entry and not IsFamily and not IsGuest then
				return
			end

			SetTimer(PowerName, tonumber(Seconds) or 0, IconKey)

			-- A family or a guest draws NOTHING in the world - no blades, no aura, no rockets. The bar
			-- is the whole of it, so there is nothing below this to run.
			if not Entry then
				return
			end

			if (tonumber(Seconds) or 0) <= 0 then
				ClearPower(PowerName)
				ClearWornVfx(PowerName)
			elseif Entry.CharacterVfxName then
				-- Worn by the player rather than placed in the world, so there is nothing to spawn
				-- and nothing to step. The timer HUD still shows it either way.
				ClearPower(PowerName)
				WearVfx(PowerName, Entry)
			elseif PowerName == "Rockets" then
				StartRockets(PowerName, Entry)
			elseif PowerName == "Earthquake" then
				SpawnQuake(PowerName, Entry)
			elseif Entry.AssetName then
				-- Guarded on AssetName rather than falling through unconditionally.
				--
				-- SpawnBlades defaults its lookup to ItemSpawns/Sawblades and its count to 2, so a power
				-- with no visuals of its own - Fertilizer - would have spawned two
				-- SAWBLADES orbiting the player. Those powers draw nothing but the HUD timer.
				SpawnBlades(PowerName, Entry)
			else
				ClearPower(PowerName)
			end
		end)

		-- Cleared on respawn, or the blades orbit a root part that no longer exists.
		-- Re-worn on respawn: the effect was parented to the old character, so it died with it
		-- while the power itself is still running on the server.
		LocalPlayer.CharacterAdded:Connect(function()
			task.wait(0.5)
			for PowerName, Entry in pairs(PowerConfig.Powers) do
				if Entry.CharacterVfxName and WornVfx[PowerName] == nil then
					local Timer = TimerEntries[PowerName]
					if Timer and Timer.ExpiresAt and os.clock() < Timer.ExpiresAt then
						WearVfx(PowerName, Entry)
					end
				end
			end
		end)

		LocalPlayer.CharacterRemoving:Connect(function()
			for PowerName in pairs(Active) do
				ClearPower(PowerName)
			end
		end)

		RunService.Heartbeat:Connect(Step)
		RunService.Heartbeat:Connect(StepTimers)
	end)
end

return PowerController
