-- FootstepController.lua
-- Gives footsteps a sound that matches what is under them - dirt on the island, sand on the seabed and
-- beaches - by swapping the sample on the character's stock footstep loop.
--
-- IT DOES NOT DECIDE WHEN A FOOTSTEP PLAYS, and that is the whole design.
--
-- Roblox's own RbxCharacterSounds already owns the footstep loop: when it starts (velocity > 0.5 AND
-- MoveDirection > 0.5), when it stops, its rolloff, and the fact that it is parented to the root part,
-- which is the only reason footsteps are positional at all. Muting that loop and rebuilding it here
-- would mean re-implementing every one of those and re-inheriting all of its edge cases - seats,
-- boats, ragdolls, swimming, the PlatformStand case BoatConfig already has a note about.
--
-- So this changes only WHICH SAMPLE that loop is playing. That was checked against the stock script
-- before being relied on rather than assumed: SoundId is assigned once, when the sound is created,
-- from its SOUND_DATA entry, and nothing reassigns it afterwards - the only thing that touches Running
-- again is playSoundIf, which sets Playing. So an override from out here survives for the life of the
-- character, and is re-applied on the next spawn because the stock script builds a fresh sound then.
--
-- IT RUNS FOR EVERY CHARACTER, not only the local player. The stock script builds these sounds on
-- every character on every client, so covering the whole roster costs one table entry each - and it
-- means another player crossing the sand actually sounds like it, which is most of the value.
--
-- THE SURFACE COMES FROM THE PART, NOT THE HUMANOID. Every walkable surface in this game is authored
-- SmoothPlastic, so Humanoid.FloorMaterial reads Plastic on the island and Plastic on the seabed. It
-- cannot tell them apart, and a footstep system built on it would have been silently wrong everywhere.
-- FootstepConfig documents the three ways a part is identified instead.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local FootstepConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG")
	:WaitForChild("World"):WaitForChild("FootstepConfig"))

local FootstepController = {}

local Tracked = {}
local Started = false

local function SoundData(SurfaceName)
	local Sounds = FootstepConfig.Sounds or {}
	return Sounds[SurfaceName] or Sounds[FootstepConfig.Default]
end

-- Quantised to 0-255 so a colour can be used as a table key. Exact for anything authored through
-- Color3.fromRGB, which every tile on the island is - see the note in the config on why this is a
-- lookup rather than a nearest-colour match with a tolerance.
local function ColorKey(Part)
	local Color = Part.Color
	return string.format("%d,%d,%d",
		math.round(Color.R * 255), math.round(Color.G * 255), math.round(Color.B * 255))
end

-- What this surface is called, in the priority FootstepConfig documents: what the part SAYS it is,
-- then its COLOUR, then what it is NAMED, then a NAME PREFIX, then its Roblox material, then default.
--
-- COLOUR OUTRANKS NAME, which looks backwards until you look at the island: every tile there is named
-- Land and tinted either sandy or earthy. Ask the name first and the answer is always Dirt, and the
-- colour rule is dead code.
local function SurfaceName(Hit, Material)
	local AttributeName = FootstepConfig.AttributeName
	if Hit and type(AttributeName) == "string" and AttributeName ~= "" then
		-- Walked a few parents up so a whole build can be labelled once. Bounded, not walked to
		-- Workspace: see the note in the config on why an unbounded walk is a trap.
		local Current = Hit
		local Remaining = tonumber(FootstepConfig.AttributeSearchDepth) or 0
		while Current and Current ~= workspace and Remaining >= 0 do
			local Value = Current:GetAttribute(AttributeName)
			if type(Value) == "string" and Value ~= "" then
				return Value
			end

			Current = Current.Parent
			Remaining -= 1
		end
	end

	local ByColor = FootstepConfig.ByColor
	if Hit and ByColor and Hit:IsA("BasePart") then
		local Named = ByColor[ColorKey(Hit)]
		if Named then
			return Named
		end
	end

	local ByPartName = FootstepConfig.ByPartName or {}
	if Hit and ByPartName[Hit.Name] then
		return ByPartName[Hit.Name]
	end

	-- Imported props, whose parts are named after the objects in the source mesh - one prefix covers a
	-- dock's deck, frame and pilings at once. See the config for why they are not matched by colour.
	--
	-- COMPARED WITH sub(), NOT find(). These names contain dots and slashes, and a dot is a Lua pattern
	-- character - "Meshes/epicdock2" passed to find() would match names it should not, and the bug
	-- would only show up on whichever prop happened to collide with it.
	--
	-- Longest match wins so the answer cannot depend on the order pairs() walks the table.
	local ByNamePrefix = FootstepConfig.ByNamePrefix
	if Hit and ByNamePrefix then
		local Name = Hit.Name
		local Best, BestLength = nil, -1
		for Prefix, Surface in pairs(ByNamePrefix) do
			local Length = #Prefix
			if Length > BestLength and Name:sub(1, Length) == Prefix then
				Best, BestLength = Surface, Length
			end
		end
		if Best then
			return Best
		end
	end

	local ByMaterial = FootstepConfig.ByMaterial or {}
	if Material and ByMaterial[Material] then
		return ByMaterial[Material]
	end

	return FootstepConfig.Default
end

-- Writes the sample onto the loop. Only when it actually changed: assigning SoundId reloads the asset
-- and restarts a looping sound, so doing it every tick would stutter the footsteps of anyone walking.
local function Apply(Entry, Name)
	if Entry.Surface == Name then
		return
	end

	local Sound = Entry.Sound
	local Data = SoundData(Name)
	if not Sound or not Sound.Parent or not Data then
		return
	end

	Entry.Surface = Name

	-- BOTH AUDIO BACKENDS. Roblox is midway through moving character sounds from Sound to AudioPlayer
	-- and the stock script carries a branch for each, so which one this place gets is not ours to
	-- assume - it can change under us with an engine update. Today it is Sound.
	if Sound:IsA("Sound") then
		Sound.SoundId = Data.SoundId
		if tonumber(Data.Volume) then
			Sound.Volume = Data.Volume
		end
		if tonumber(Data.PlaybackSpeed) then
			Sound.PlaybackSpeed = Data.PlaybackSpeed
		end
	elseif Sound:IsA("AudioPlayer") then
		Sound.AssetId = Data.SoundId
		if tonumber(Data.PlaybackSpeed) then
			Sound.PlaybackSpeed = Data.PlaybackSpeed
		end
	end
end

-- Keeps the loop's rate in step with how fast the character is actually moving.
--
-- Apply above writes the rate ONCE, when the surface changes - so a player who then upgraded their
-- walk speed, drank a potion or bought a pass kept plodding at the pace of whatever ground they last
-- stepped onto. This runs on the same tick as the surface check, which is cheap and often enough that
-- the change is inaudible as a change.
--
-- Written only when it has actually moved, because assigning PlaybackSpeed on a playing loop is not
-- free and the value is usually identical from one tick to the next.
local function ApplyPace(Entry)
	local Sound = Entry.Sound
	local Humanoid = Entry.Humanoid
	if not Sound or not Sound.Parent or not Humanoid then
		return
	end

	local Data = SoundData(Entry.Surface)
	local Base = Data and tonumber(Data.PlaybackSpeed) or 1

	local Reference = tonumber(FootstepConfig.ReferenceWalkSpeed) or 16
	if Reference <= 0 then
		return
	end

	-- The speed it is actually TRAVELLING, not the speed it is allowed to travel: WalkSpeed is a
	-- ceiling, and a character walking into a wall or nudging a stick would otherwise sound like a
	-- sprint.
	local Velocity = Entry.Root and Entry.Root.AssemblyLinearVelocity or Vector3.zero
	local Speed = Vector3.new(Velocity.X, 0, Velocity.Z).Magnitude

	local Wanted = math.clamp(
		Base * (Speed / Reference),
		tonumber(FootstepConfig.MinPlaybackSpeed) or 0.75,
		tonumber(FootstepConfig.MaxPlaybackSpeed) or 1.5)

	if math.abs(Sound.PlaybackSpeed - Wanted) > 0.02 then
		Sound.PlaybackSpeed = Wanted
	end
end

local function Attach(Player, Character)
	local Entry = { Character = Character }
	Tracked[Player] = Entry

	task.spawn(function()
		local Root = Character:WaitForChild("HumanoidRootPart", 10)
		local Humanoid = Character:WaitForChild("Humanoid", 10)
		if not Root or not Humanoid then
			return
		end

		-- WAITED FOR, not looked up. The stock script creates these sounds a moment AFTER the character
		-- arrives, so a FindFirstChild here would miss on every single spawn and footsteps would stay
		-- plastic forever with nothing in the log to say why.
		local Sound = Root:WaitForChild("Running", 10)
		if not Sound then
			return
		end

		-- Respawned, or left, while we were waiting - so this entry is already stale and writing to it
		-- would resurrect a dead character's sound over the live one.
		if Tracked[Player] ~= Entry then
			return
		end

		local Params = RaycastParams.new()
		Params.FilterType = Enum.RaycastFilterType.Exclude
		Params.FilterDescendantsInstances = { Character }

		Entry.Root = Root
		Entry.Humanoid = Humanoid
		Entry.Sound = Sound
		Entry.Params = Params
		Entry.NextCheck = 0
	end)
end

local function Step()
	local Now = os.clock()
	local SkipWhileSwimming = FootstepConfig.SkipWhileSwimming ~= false
	local Interval = tonumber(FootstepConfig.CheckSeconds) or 0.12
	local Length = tonumber(FootstepConfig.RayLength) or 8
	local Down = Vector3.new(0, -Length, 0)

	for Player, Entry in pairs(Tracked) do
		local Root = Entry.Root
		if not Root or not Root.Parent or not Entry.Sound or not Entry.Sound.Parent then
			continue
		end
		if Now < (Entry.NextCheck or 0) then
			continue
		end

		Entry.NextCheck = Now + Interval

		-- ONLY WHILE THEY ARE ACTUALLY WALKING, which is the same condition the stock loop plays under.
		-- A character standing still cannot hear a footstep, so resolving the ground beneath it would be
		-- a raycast per player per tick spent on nothing at all.
		if Entry.Humanoid.MoveDirection.Magnitude <= 0.1 then
			continue
		end

		-- AND NOT WHILE THEY ARE IN THE WATER - see the note in the config. Swimming has its own sound,
		-- and this is what keeps the seabed out of the surface rules without costing the beaches theirs.
		--
		-- Read off the HUMANOID rather than asked of SwimController, because this runs for every
		-- character and SwimController only knows about the local player. SwimController puts the
		-- humanoid into the Swimming state to get the pose and the sound, and that state replicates, so
		-- another player's swim is visible from here too.
		if SkipWhileSwimming and Entry.Humanoid:GetState() == Enum.HumanoidStateType.Swimming then
			continue
		end

		local Result = workspace:Raycast(Root.Position, Down, Entry.Params)
		Apply(Entry, SurfaceName(Result and Result.Instance, Result and Result.Material))

		-- AFTER Apply, because a surface change rewrites PlaybackSpeed from the sample's own base value
		-- and this is what puts the player's actual pace back on top of it.
		ApplyPace(Entry)
	end
end

function FootstepController.Start()
	if Started or FootstepConfig.Enabled == false then
		return
	end

	Started = true

	local function Hook(Player)
		Player.CharacterAdded:Connect(function(Character)
			Attach(Player, Character)
		end)

		-- Already spawned before this ran, which is the normal case for the local player.
		if Player.Character then
			Attach(Player, Player.Character)
		end
	end

	for _, Player in ipairs(Players:GetPlayers()) do
		Hook(Player)
	end

	Players.PlayerAdded:Connect(Hook)
	Players.PlayerRemoving:Connect(function(Player)
		Tracked[Player] = nil
	end)

	RunService.Heartbeat:Connect(Step)
end

return FootstepController
