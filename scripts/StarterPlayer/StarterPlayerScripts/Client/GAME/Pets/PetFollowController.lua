-- PetFollowController.luau
-- Following pets (v3.9.349): every player's following pets walk with them, drawn on EVERY client from the
-- PetList attribute PetService mirrors onto each player - so they move smoothly for everyone and cost the
-- server nothing. Tuning: EggConfig.Follow and EggConfig.Petting.
--
-- BEHAVIOUR
--   Each follower has a spot behind its owner (EggConfig.Follow.Offsets, by slot) and walks to it with its
--   Walk animation, trotting faster to keep up. When the owner stands still it wanders a little, then sits
--   and looks at them. It hops when the owner jumps and to climb a step, sticks to the ground, and in the
--   sea floats at the surface with its Swim animation (sea level = BoatConfig.SeaLevelPartName). Too far from
--   its spot, or stuck below/above a ledge, and it POOFS back beside its owner - a puff where it left and
--   where it lands. While its owner is on the boat it sits and waits where it was, and poofs back once the
--   owner is on land again.
--
-- PETTING (your own pets only): a small "Pet" prompt above your pet whenever petting is off cooldown - moving
-- or still (v3.9.509), not in the sea, off a boat or while an egg hatches (v3.9.512). The server (PetService) decides; this plays the hearts, the hop, the sound, the
-- toast and the boost timer, and toasts again when petting is ready.
--
-- API:
--   PetFollowController.Start()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local EggConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("EggConfig"))
local BoatConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BoatConfig"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local GameClient = script.Parent.Parent

local PetFollowController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local Follow = EggConfig.Follow
local Petting = EggConfig.Petting
local PINK = Color3.fromRGB(255, 120, 190)

local Holder = nil -- workspace folder the pet models live in (client-only)
local Followers = {} -- Player -> { [Uid] = State }
local Owners = {} -- Player -> { LastVY, JumpAt }
local RayParams = RaycastParams.new()
RayParams.FilterType = Enum.RaycastFilterType.Exclude
RayParams.RespectCanCollide = true
RayParams.IgnoreWater = true

local PowerController, SwimController, BoatController, EggOpenController = nil, nil, nil, nil
local PetRemote = nil

local function SoftRequire(...)
	local Current = GameClient
	for _, Name in ipairs({ ... }) do
		Current = Current and Current:FindFirstChild(Name)
	end
	if not Current then
		return nil
	end
	local Ok, Module = pcall(require, Current)
	return Ok and Module or nil
end

local function GameAssets()
	return ReplicatedStorage:WaitForChild("Assets"):WaitForChild("GAME")
end

local function Toast(Text, Colour)
	pcall(function()
		ToastsService:SpawnNotification(Text, 3, Colour or PINK, LocalPlayer)
	end)
end

local function PlaySound(Name)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Found = Sfx and Sfx:FindFirstChild(Name, true)
	if not Found or not Found:IsA("Sound") then
		return
	end
	local Sound = Found:Clone()
	Sound.Parent = SoundService
	Sound:Play()
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
end

local function SeaLevel()
	local Part = workspace:FindFirstChild(BoatConfig.SeaLevelPartName or "OceanTop", true)
	return Part and Part:IsA("BasePart") and Part.Position.Y or -16.9
end

local function ServerNow()
	return workspace:GetServerTimeNow()
end

-- ---------------------------------------------------------------------------------------------
-- Effects
-- ---------------------------------------------------------------------------------------------

local function FxPart(At)
	local Part = Instance.new("Part")
	Part.Name = "_PetFx"
	Part.Anchored = true
	Part.CanCollide = false
	Part.CanQuery = false
	Part.CanTouch = false
	Part.Transparency = 1
	Part.Size = Vector3.new(0.2, 0.2, 0.2)
	Part.CFrame = CFrame.new(At)
	Part.Parent = Holder
	Debris:AddItem(Part, 3)
	return Part
end

-- A puff of smoke and a few sparkles - where a pet poofs out and where it lands.
local function Poof(At, Size)
	local Part = FxPart(At)
	local Smoke = Instance.new("ParticleEmitter")
	Smoke.Texture = "rbxasset://textures/particles/smoke_main.dds"
	Smoke.Color = ColorSequence.new(Color3.new(1, 1, 1))
	Smoke.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, Size * 0.6), NumberSequenceKeypoint.new(1, Size * 1.4) })
	Smoke.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 1) })
	Smoke.Lifetime = NumberRange.new(0.45, 0.7)
	Smoke.Speed = NumberRange.new(3, 6)
	Smoke.SpreadAngle = Vector2.new(180, 180)
	Smoke.Drag = 6
	Smoke.Rotation = NumberRange.new(0, 360)
	Smoke.Enabled = false
	Smoke.Parent = Part
	Smoke:Emit(14)
	local Template = GameAssets():FindFirstChild("FX_Assets") and GameAssets().FX_Assets:FindFirstChild("Sparkles")
	local Sparkle = Template and Template:FindFirstChildOfClass("ParticleEmitter")
	if Sparkle then
		local Copy = Sparkle:Clone()
		Copy.Enabled = false
		Copy.Parent = Part
		Copy:Emit(10)
	end
end

local function Splash(At)
	local Template = GameAssets():FindFirstChild("FX_Assets") and GameAssets().FX_Assets:FindFirstChild("Splash")
	if not Template then
		return
	end
	local Copy = Template:Clone()
	Copy.Anchored = true
	Copy.CanCollide = false
	Copy.CanQuery = false
	Copy.Transparency = 1
	Copy.CFrame = CFrame.new(At)
	Copy.Parent = Holder
	for _, Emitter in ipairs(Copy:GetDescendants()) do
		if Emitter:IsA("ParticleEmitter") then
			Emitter.Enabled = false
			Emitter:Emit(6)
		end
	end
	Debris:AddItem(Copy, 3)
end

local function Hearts(At, Count)
	local Part = FxPart(At)
	local Heart = Instance.new("ParticleEmitter")
	Heart.Texture = Petting.HeartImage
	Heart.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(0.2, 0.9), NumberSequenceKeypoint.new(1, 0) })
	Heart.Lifetime = NumberRange.new(0.8, 1.2)
	Heart.Speed = NumberRange.new(4, 7)
	Heart.SpreadAngle = Vector2.new(40, 40)
	Heart.EmissionDirection = Enum.NormalId.Top
	Heart.Acceleration = Vector3.new(0, 2, 0)
	Heart.Drag = 2
	Heart.Rotation = NumberRange.new(-20, 20)
	Heart.LightEmission = 0.2
	Heart.Enabled = false
	Heart.Parent = Part
	Heart:Emit(Count)
end

-- ---------------------------------------------------------------------------------------------
-- Pets
-- ---------------------------------------------------------------------------------------------

local function LoadTracks(Pet, PetId)
	local Tracks = {}
	local Folder = Pet:FindFirstChild("Animations")
	-- WalkFrom (v3.9.352): this pet borrows another pet's Walk animation.
	local Info = EggConfig.Pets[PetId]
	local WalkSource = nil
	if Info and Info.WalkFrom then
		local Donor = EggConfig.FindPetModel(GameAssets(), Info.WalkFrom)
		local DonorFolder = Donor and Donor:FindFirstChild("Animations")
		WalkSource = DonorFolder and DonorFolder:FindFirstChild("Walk")
	end
	local Controller = Pet:FindFirstChildWhichIsA("AnimationController", true) or Pet:FindFirstChildWhichIsA("Humanoid", true)
	if not (Folder and Controller) then
		return Tracks
	end
	local Animator = Controller:FindFirstChildOfClass("Animator") or Instance.new("Animator")
	Animator.Parent = Controller
	for _, Name in ipairs({ "Walk", "Sit", "Swim", "Pet" }) do
		local Animation = (Name == "Walk" and WalkSource) or Folder:FindFirstChild(Name)
		if Animation and Animation:IsA("Animation") then
			local Ok, Track = pcall(function()
				return Animator:LoadAnimation(Animation)
			end)
			if Ok and Track then
				Track.Looped = Name ~= "Pet"
				-- The petting reaction plays over anything; walking/swimming over sitting.
				Track.Priority = (Name == "Pet" and Enum.AnimationPriority.Action)
					or (Name == "Sit" and Enum.AnimationPriority.Idle)
					or Enum.AnimationPriority.Movement
				Tracks[Name] = Track
			end
		end
	end
	return Tracks
end

local function SetAnim(State, Name, Speed)
	if State.Anim ~= Name then
		if State.Anim and State.Tracks[State.Anim] then
			State.Tracks[State.Anim]:Stop(0.2)
		end
		State.Anim = Name
		if Name and State.Tracks[Name] then
			State.Tracks[Name]:Play(0.2)
		end
	end
	if Name and State.Tracks[Name] and Speed then
		State.Tracks[Name]:AdjustSpeed(Speed)
	end
end

local function GroundY(X, Z, FromY)
	local Origin = Vector3.new(X, FromY + 6, Z)
	local Hit = workspace:Raycast(Origin, Vector3.new(0, -80, 0), RayParams)
	return Hit and Hit.Position.Y or nil
end

local function OwnerRoot(Player)
	local Character = Player.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	local Humanoid = Character and Character:FindFirstChildOfClass("Humanoid")
	if Root and Humanoid and Humanoid.Health > 0 then
		return Root, Humanoid
	end
	return nil
end

local function SpotFor(State, Root)
	local Look = Root.CFrame.LookVector * Vector3.new(1, 0, 1)
	Look = Look.Magnitude > 0.01 and Look.Unit or Vector3.new(0, 0, -1)
	local Right = Look:Cross(Vector3.yAxis)
	local Offset = Follow.Offsets[State.Slot] or Follow.Offsets[#Follow.Offsets]
	return Root.Position + Right * Offset.X - Look * Offset.Z
end

local function OwnerFootY(Root, Humanoid)
	return Root.Position.Y - (Humanoid.HipHeight + Root.Size.Y / 2)
end

local function Teleport(State, Spot, FootY, WithPoof)
	if WithPoof then
		Poof(State.Pos + Vector3.new(0, State.Height * 0.5, 0), State.Height)
	end
	local Ground = GroundY(Spot.X, Spot.Z, FootY + 2)
	local Y = Ground or FootY
	State.Pos = Vector3.new(Spot.X, Y, Spot.Z)
	State.Y = Y
	State.Vel = Vector3.zero
	State.SetOffAt = nil
	State.StuckFor = 0
	State.Mode = "Follow"
	State.Idle = 0
	State.Wandered = false
	State.WanderTo = nil
	if WithPoof then
		Poof(State.Pos + Vector3.new(0, State.Height * 0.5, 0), State.Height)
		-- A little pop as it lands.
		State.PopT = 0
	end
end

-- Petting prompt (local pets only).
local PettingBusy = false

-- THE PET PROMPT COMES FIRST (v3.9.508) [Marc: "always priorotise the petting e prompt than the other stuff"].
-- It is on E like the buildings' prompts, and Roblox shows ONE prompt per key (OnePerButton) - the nearest, which
-- is not always the pet. (v3.9.507 did the opposite - the pet's prompt stepped aside - and Marc reversed it.)
-- While the pet's prompt is up and you are in its range, every other prompt with you in ITS range is switched
-- off on this client only, and switched back on the moment that stops. One switched back on by its own owner
-- meanwhile is simply let go. Other prompts are collected as they appear (not searched for each time) and the
-- check runs a few times a second, so this costs next to nothing.
local OtherPrompts = {} -- [ProximityPrompt] = true
local Suppressed = {} -- [ProximityPrompt] = Connection: off because of the pet
local PetPromptLive = false -- a prompt of yours is up with you in its range (Step sets it)
local PetPromptLiveNext = false -- gathered during this frame's follower updates
local NextPromptSweep = 0
local PROMPT_SWEEP_SECONDS = 0.25

local function TrackPrompt(Instance)
	if Instance:IsA("ProximityPrompt") and Instance.Name ~= "PetPrompt" then
		OtherPrompts[Instance] = true
	end
end

local function PromptPosition(Prompt)
	local Parent = Prompt.Parent
	if Parent:IsA("Attachment") then
		return Parent.WorldPosition
	elseif Parent:IsA("BasePart") then
		return Parent.Position
	elseif Parent:IsA("Model") then
		return Parent:GetPivot().Position
	end
	return nil
end

local function Release(Prompt)
	local Connection = Suppressed[Prompt]
	if not Connection then
		return
	end
	Suppressed[Prompt] = nil
	Connection:Disconnect()
	if Prompt.Parent then
		Prompt.Enabled = true
	end
end

local function SweepOtherPrompts()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	for Prompt in pairs(OtherPrompts) do
		if not Prompt.Parent then
			OtherPrompts[Prompt] = nil
			if Suppressed[Prompt] then
				Suppressed[Prompt]:Disconnect()
				Suppressed[Prompt] = nil
			end
		elseif PetPromptLive and Root and Prompt:IsDescendantOf(workspace) then
			local Position = PromptPosition(Prompt)
			local InRange = Position and (Position - Root.Position).Magnitude <= Prompt.MaxActivationDistance + 1
			if InRange and Prompt.Enabled and not Suppressed[Prompt] then
				Prompt.Enabled = false
				-- Turned back on by whoever owns it: theirs again, not ours to restore later.
				Suppressed[Prompt] = Prompt:GetPropertyChangedSignal("Enabled"):Connect(function()
					if Prompt.Enabled and Suppressed[Prompt] then
						Suppressed[Prompt]:Disconnect()
						Suppressed[Prompt] = nil
					end
				end)
			elseif not InRange then
				Release(Prompt)
			end
		else
			Release(Prompt)
		end
	end
end

local function PlayPetReaction(State)
	local Top = State.Pos + Vector3.new(0, State.Height + 0.3, 0)
	Hearts(Top, 12)
	PlaySound(Petting.Sound or "EggReveal")
	State.HopT = 0
	local Track = State.Tracks.Pet
	if Track then
		if State.Anim and State.Tracks[State.Anim] then
			State.Tracks[State.Anim]:Stop(0.1)
		end
		State.Anim = nil
		Track:Play(0.1)
		State.ReactUntil = os.clock() + math.max(1, Track.Length > 0 and Track.Length or 1.5)
	end
end

local function TryPet(State)
	if PettingBusy or not PetRemote then
		return
	end
	PettingBusy = true
	local Ok, Result = pcall(function()
		return PetRemote:InvokeServer(State.Uid)
	end)
	PettingBusy = false
	if not Ok or type(Result) ~= "table" then
		return
	end
	if Result.Ok then
		PlayPetReaction(State)
		local Minutes = math.floor((Petting.CooldownSeconds or 600) / 60 + 0.5)
		Toast("Happy Pet Boost Activated! Ready again in " .. Minutes .. " minutes!")
		if PowerController and PowerController.SetCustomTimer then
			PowerController.SetCustomTimer("PetHappy", Petting.BoostSeconds, Petting.BoostIcon)
		end
	elseif Result.Error == "Cooldown" then
		local Left = math.max(1, math.ceil((tonumber(Result.Seconds) or 0) / 60))
		Toast("You can pet again in " .. Left .. " minute" .. (Left == 1 and "" or "s"), Color3.fromRGB(255, 75, 78))
	end
end

local function AddPrompt(State)
	local At = Instance.new("Attachment")
	At.Name = "PetPromptAt"
	At.Parent = State.Root
	local Prompt = Instance.new("ProximityPrompt")
	Prompt.Name = "PetPrompt"
	Prompt.Style = Enum.ProximityPromptStyle.Custom
	Prompt:SetAttribute("RivetCustomPrompt", true)
	Prompt:SetAttribute("RivetPromptScale", Petting.PromptScale or 0.7)
	Prompt.ActionText = "Pet"
	Prompt.ObjectText = ""
	Prompt.KeyboardKeyCode = Enum.KeyCode.E
	Prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
	Prompt.HoldDuration = 0
	Prompt.MaxActivationDistance = Petting.PromptDistance or 7
	Prompt.RequiresLineOfSight = false
	Prompt.ClickablePrompt = true
	Prompt.Exclusivity = Enum.ProximityPromptExclusivity.OnePerButton
	Prompt.Enabled = false
	Prompt.Parent = At
	Prompt.Triggered:Connect(function()
		task.spawn(TryPet, State)
	end)
	State.PromptAt = At
	State.Prompt = Prompt
end

local function Spawn(Player, Uid, PetId, Slot)
	local Template = EggConfig.FindPetModel(GameAssets(), PetId)
	if not Template then
		return nil
	end
	local Pet = Template:Clone()
	Pet.Name = Player.Name .. "_" .. PetId .. "_" .. Uid
	local Root = Pet:FindFirstChild("HumanoidRootPart") or Pet.PrimaryPart or Pet:FindFirstChildWhichIsA("BasePart", true)
	for _, Part in ipairs(Pet:GetDescendants()) do
		if Part:IsA("BasePart") then
			Part.CanCollide = false
			Part.CanQuery = false
			Part.CanTouch = false
			Part.Massless = true
			Part.Anchored = Part == Root -- the root is posed each frame; the joints animate the rest
		elseif Part:IsA("LuaSourceContainer") then
			Part:Destroy()
		end
	end
	Pet.PrimaryPart = Root
	local Box, Size = Pet:GetBoundingBox()
	local FootOffset = Pet:GetPivot().Y - (Box.Y - Size.Y / 2)
	Pet.Parent = Holder

	local State = {
		Player = Player,
		Uid = Uid,
		PetId = PetId,
		Slot = Slot,
		Model = Pet,
		Root = Root,
		Tracks = LoadTracks(Pet, PetId),
		-- A FLYING pet (FlyHeight on the model - the Owl) hovers instead of standing frozen; see SetAnim below.
		Flying = Pet:GetAttribute("FlyHeight") ~= nil,
		Height = Size.Y,
		FootOffset = FootOffset,
		BaseScale = Pet:GetScale(),
		Pos = Vector3.zero,
		Y = 0,
		Look = Vector3.new(0, 0, -1),
		Mode = "Follow",
		Idle = 0,
		StuckFor = 0,
		Phase = math.random() * 10,
	}
	local OwnerPart, Humanoid = OwnerRoot(Player)
	if OwnerPart then
		-- Placed at its spot first, so the poof-in happens there rather than at the map origin.
		local Spot = SpotFor(State, OwnerPart)
		State.Pos = Spot
		Teleport(State, Spot, OwnerFootY(OwnerPart, Humanoid), false)
		Poof(State.Pos + Vector3.new(0, State.Height * 0.5, 0), State.Height)
		State.PopT = 0
	end
	if Player == LocalPlayer then
		AddPrompt(State)
	end
	return State
end

local function Despawn(State, WithPoof)
	if WithPoof and State.Model.Parent then
		Poof(State.Pos + Vector3.new(0, State.Height * 0.5, 0), State.Height)
	end
	State.Model:Destroy()
end

-- The pets a player has following them, in slot order.
local function Wanted(Player)
	local List = {}
	local Raw = Player:GetAttribute(EggConfig.ListAttribute)
	if type(Raw) == "string" then
		for Item in Raw:gmatch("[^,]+") do
			local Uid, PetId, Place = Item:match("^(%d+):([^:]+):?(.*)$")
			if Uid and Place == "Follow" and EggConfig.Pets[PetId] then
				table.insert(List, { Uid = tonumber(Uid), Id = PetId })
			end
		end
	end
	table.sort(List, function(A, B)
		return A.Uid < B.Uid
	end)
	return List
end

local function Sync(Player)
	local Have = Followers[Player] or {}
	Followers[Player] = Have
	local Keep = {}
	for Slot, Entry in ipairs(Wanted(Player)) do
		Keep[Entry.Uid] = true
		local State = Have[Entry.Uid]
		if State and State.PetId ~= Entry.Id then
			Despawn(State, true)
			State = nil
			Have[Entry.Uid] = nil
		end
		if not State then
			Have[Entry.Uid] = Spawn(Player, Entry.Uid, Entry.Id, Slot)
		else
			State.Slot = Slot
		end
	end
	for Uid, State in pairs(Have) do
		if not Keep[Uid] then
			Despawn(State, true)
			Have[Uid] = nil
		end
	end
end

local function ClearPlayer(Player)
	for _, State in pairs(Followers[Player] or {}) do
		Despawn(State, false)
	end
	Followers[Player] = nil
	Owners[Player] = nil
end

-- ---------------------------------------------------------------------------------------------
-- Every frame
-- ---------------------------------------------------------------------------------------------

local function IsSeated(Player, Humanoid)
	if Humanoid.SeatPart ~= nil or Humanoid.Sit then
		return true
	end
	if Player == LocalPlayer and BoatController and type(BoatController.GetSeatedBoat) == "function" then
		local Ok, Boat = pcall(BoatController.GetSeatedBoat)
		return Ok and Boat ~= nil
	end
	return false
end

local function IsSwimming(Player, Humanoid)
	if Player == LocalPlayer and SwimController and type(SwimController.IsSwimming) == "function" then
		local Ok, Swimming = pcall(SwimController.IsSwimming)
		if Ok and Swimming then
			return true
		end
	end
	return Humanoid:GetState() == Enum.HumanoidStateType.Swimming
end

-- The point Distance studs back along the owner's trail (Owner.Trail, newest first), nudged Side studs to
-- the side of the path there. Falls back to straight behind the owner while the trail is still short.
local function TrailPoint(Owner, Root, Distance, Side)
	local Trail = Owner.Trail
	local Prev = Vector3.new(Root.Position.X, 0, Root.Position.Z)
	local Walked = 0
	local Dir = nil
	for _, Point in ipairs(Trail) do
		local Seg = Point - Prev
		local Len = Seg.Magnitude
		if Len > 0.001 then
			Dir = -Seg.Unit -- direction of travel along this stretch
			if Walked + Len >= Distance then
				local At = Prev + Seg.Unit * (Distance - Walked)
				local Right = Dir:Cross(Vector3.yAxis)
				return At + Right * Side
			end
			Walked += Len
			Prev = Point
		end
	end
	-- Trail too short: carry on straight back from its end.
	local Look = Root.CFrame.LookVector * Vector3.new(1, 0, 1)
	Look = Dir or (Look.Magnitude > 0.01 and Look.Unit or Vector3.new(0, 0, -1))
	local Right = Look:Cross(Vector3.yAxis)
	return Prev - Look * (Distance - Walked) + Right * Side
end

local function TurnToward(Current, Wanted, MaxRadians)
	local A = math.atan2(-Current.X, -Current.Z)
	local B = math.atan2(-Wanted.X, -Wanted.Z)
	local D = (B - A + math.pi) % (math.pi * 2) - math.pi
	A += math.clamp(D, -MaxRadians, MaxRadians)
	return Vector3.new(-math.sin(A), 0, -math.cos(A))
end

local function StepPet(State, Root, Humanoid, Owner, Dt, Now, CameraPos)
	local OwnerVel = Root.AssemblyLinearVelocity
	local OwnerSpeed = Vector3.new(OwnerVel.X, 0, OwnerVel.Z).Magnitude
	local OwnerMoving = OwnerSpeed > 1.5
	local FootY = OwnerFootY(Root, Humanoid)
	local Seated = IsSeated(State.Player, Humanoid)
	local OwnerFlat = Vector3.new(Root.Position.X, 0, Root.Position.Z)

	-- Where along the trail this pet walks: further back for each slot, alternating sides.
	local Back = (Follow.FollowDistance or 4.5) + (State.Slot - 1) * (Follow.SlotSpacing or 2.5)
	local Side = (State.Slot % 2 == 1 and -1 or 1) * (Follow.SideOffset or 1.6)
	local Target = TrailPoint(Owner, Root, Back, Side)
	local Spot = Vector3.new(Target.X, Root.Position.Y, Target.Z) -- for poofs

	-- Far from the camera (someone else's pet across the map): keep it near its owner, skip the rest.
	if State.Player ~= LocalPlayer and (Root.Position - CameraPos).Magnitude > (Follow.DrawRange or 250) then
		State.Pos = Vector3.new(Target.X, FootY, Target.Z)
		State.Y = FootY
		State.Vel = Vector3.zero
		local At = State.Pos + Vector3.new(0, State.FootOffset, 0)
		State.Model:PivotTo(CFrame.lookAt(At, At + State.Look))
		return
	end

	-- ON THE BOAT: sit and wait where it is; back to its owner (with a poof) once they are on land.
	if Seated then
		State.Waiting = true
	end
	if State.Waiting then
		local UnderOwner = not Seated and GroundY(Root.Position.X, Root.Position.Z, FootY + 1) or nil
		local OnLand = not Seated and not IsSwimming(State.Player, Humanoid) and UnderOwner ~= nil
			and UnderOwner > SeaLevel() - 0.2 and math.abs(UnderOwner - FootY) < 4
		if OnLand then
			State.Waiting = false
			Teleport(State, Spot, FootY, true)
		else
			State.Mode = "Sit"
		end
	end

	local Flat = Vector3.new(State.Pos.X, 0, State.Pos.Z)
	local ToTarget = Target - Flat
	local Distance = ToTarget.Magnitude
	local FromOwner = (OwnerFlat - Flat).Magnitude
	local Wanted = Vector3.zero -- the velocity it wants this frame

	if not State.Waiting then
		-- Lost: too far, or stuck above/below a ledge.
		if FromOwner > (Follow.PoofDistance or 55) then
			Teleport(State, Spot, FootY, true)
			return
		elseif FromOwner > 8 and math.abs(State.Y - FootY) > 9 then
			State.StuckFor += Dt
			if State.StuckFor > (Follow.StuckSeconds or 2.5) then
				Teleport(State, Spot, FootY, true)
				return
			end
		else
			State.StuckFor = 0
		end

		-- Owner jumped: hop too, a beat later, if it is close by.
		if Owner.JumpAt and Owner.JumpAt > (State.LastJump or 0) then
			State.LastJump = Owner.JumpAt
			if not State.InWater and FromOwner < 8 then
				State.HopAt = Now + 0.08 + math.random() * 0.15
			end
		end
		if State.HopAt and Now >= State.HopAt then
			State.HopAt = nil
			State.HopT = 0
		end

		-- SETTING OFF: only once its trail spot has moved away from it, after a short random beat.
		local Going = State.Mode == "Follow"
		if not Going then
			if Distance > (Follow.StartDistance or 2.5) and FromOwner > Back * 0.8 then
				if not State.SetOffAt then
					local Delay = Follow.ReactDelay or { 0.15, 0.45 }
					State.SetOffAt = Now + Delay[1] + math.random() * (Delay[2] - Delay[1])
				elseif Now >= State.SetOffAt then
					if State.Mode == "Sit" then
						State.HopT = 0 -- hops up to go
					end
					State.Mode = "Follow"
					State.SetOffAt = nil
					Going = true
				end
			else
				State.SetOffAt = nil
			end
		end

		if Going then
			State.Idle = 0
			State.Wandered = false
			State.WanderTo = nil
			-- Walk when close, trot when behind, ease in as it arrives.
			local Pace = math.max(OwnerSpeed, Follow.MinSpeed and Follow.MinSpeed * 0.7 or 7)
			if Distance > 7 then
				Pace = math.max(Pace, OwnerSpeed * (Follow.CatchUp or 1.2)) * (Distance > 14 and 1.5 or 1.15)
			end
			Pace *= math.clamp(Distance / 3, 0.25, 1)
			if Distance > 0.6 then
				Wanted = ToTarget.Unit * Pace
			end
			-- Arrived and the owner has stopped: stand.
			if Distance < 0.8 and not OwnerMoving then
				State.Mode = "Idle"
			end
		else
			if not OwnerMoving then
				State.Idle += Dt
			end
			-- PETTABLE: SIT AT ONCE (v3.9.410) [Marc: "it should be instant if it's available"]. The "Pet" prompt
			-- only shows on a SITTING pet, and a pet only sat after a wander and SitAfter (4.5 s) of standing
			-- still. While petting is off cooldown, YOUR pet skips the wander and sits as soon as it has
			-- arrived (Follow.PettableSitAfter), so the prompt is up straight away. On cooldown it idles as before.
			-- State.Prompt exists only on the local player's own pets, so nobody else's pets change.
			local Pettable = State.Prompt ~= nil
				and (LocalPlayer:GetAttribute(EggConfig.PettingReadyAttribute) or 0) <= ServerNow()
			if Pettable and State.Mode ~= "Sit" and not State.WanderTo
				and State.Idle > (Follow.PettableSitAfter or 0.25) then
				State.Mode = "Sit"
			end
			if not Pettable and State.Mode ~= "Sit" and not State.Wandered and State.Idle > (Follow.WanderAfter or 1.5) then
				State.Wandered = true
				local Angle = math.random() * math.pi * 2
				local Radius = 2.5 + math.random() * ((Follow.WanderRadius or 5) - 2.5)
				State.WanderTo = OwnerFlat + Vector3.new(math.cos(Angle) * Radius, 0, math.sin(Angle) * Radius)
				State.Mode = "Wander"
			end
			if State.Mode == "Wander" and State.WanderTo then
				local ToWander = State.WanderTo - Flat
				if ToWander.Magnitude > 0.6 then
					Wanted = ToWander.Unit * 3.5 * math.clamp(ToWander.Magnitude / 2, 0.4, 1)
				else
					State.WanderTo = nil
					State.Mode = "Idle"
				end
			end
			if State.Idle > (Follow.SitAfter or 4.5) and State.Mode ~= "Sit" and not State.WanderTo then
				State.Mode = "Sit"
			end
		end
	end

	-- SPEED: eased toward what it wants, so it accelerates and slows down rather than snapping.
	State.Vel = State.Vel or Vector3.zero
	local Blend = 1 - math.exp(-(Follow.Accel or 5) * Dt)
	State.Vel = State.Vel:Lerp(Wanted, Blend)
	local Speed = State.Vel.Magnitude
	if Speed < 0.05 and Wanted.Magnitude == 0 then
		State.Vel = Vector3.zero
		Speed = 0
	end

	-- FACING: turns at a natural rate - toward where it is going, or its owner when standing still.
	local MaxTurn = math.rad(Follow.TurnRate or 300) * Dt
	if Speed > 0.4 then
		State.Look = TurnToward(State.Look, State.Vel.Unit, MaxTurn)
		-- Still facing well away from where it wants to go: turn first, then move (no moonwalking).
		local Facing = State.Look:Dot(State.Vel.Unit)
		if Facing < 0.3 then
			State.Vel *= math.max(0, Facing + 0.3)
		end
	else
		local ToOwner = OwnerFlat - Flat
		if ToOwner.Magnitude > 0.5 then
			State.Look = TurnToward(State.Look, ToOwner.Unit, MaxTurn * 0.5)
		end
	end
	Flat += State.Vel * Dt

	-- GROUND OR WATER under it.
	local Sea = SeaLevel()
	local Ground = GroundY(Flat.X, Flat.Z, math.max(State.Y, FootY))
	local InWater = Ground == nil or Ground < Sea - 0.2
	local BaseY
	if InWater then
		BaseY = Sea - State.Height * (Follow.SwimSink or 0.55) + math.sin((Now + State.Phase) * 3) * 0.1
		if not State.InWater then
			Splash(Vector3.new(Flat.X, Sea, Flat.Z))
		end
		if Speed > 1 and Now - (State.LastRipple or 0) > 0.9 then
			State.LastRipple = Now
			Splash(Vector3.new(Flat.X, Sea, Flat.Z))
		end
	else
		BaseY = Ground
		if BaseY - State.Y > 1.4 and not State.HopT then
			State.HopT = 0 -- a step up: hop it
		end
	end
	State.InWater = InWater
	State.Y += (BaseY - State.Y) * math.min(1, Dt * (InWater and 6 or 14))
	State.Pos = Vector3.new(Flat.X, State.Y, Flat.Z)

	local Hop = 0
	if State.HopT then
		State.HopT += Dt
		local P = State.HopT / 0.4
		if P >= 1 then
			State.HopT = nil
		else
			Hop = math.sin(math.pi * P) * (Follow.HopHeight or 2.2)
		end
	end
	local Pop = 1
	if State.PopT then
		State.PopT += Dt
		local P = State.PopT / 0.3
		if P >= 1 then
			State.PopT = nil
		else
			Pop = 0.4 + 0.6 * math.sin(P * math.pi / 2)
		end
	end
	if Pop ~= State.LastPop then
		State.LastPop = Pop
		pcall(function()
			State.Model:ScaleTo(State.BaseScale * Pop)
		end)
	end

	-- HOVER (v3.9.441): a pet with EggConfig.Pets[id].Hover = { Lift, Amplitude, Speed } floats a little off
	-- the ground and bobs up and down (the Owl). Each pet bobs on its own phase, so two never move in step.
	local HoverInfo = EggConfig.Pets[State.PetId]
	local Hover = HoverInfo and HoverInfo.Hover
	if Hover then
		-- SyncToFlap (v3.9.442): the bob follows the wings. Read from the Walk track's own clock, so it can
		-- never drift: the body is highest as each downstroke ends and dips as the wings rise, like a real
		-- bird. FlapsPerLoop = wingbeats in one loop of the animation. No flapping (sitting, standing) -> it
		-- settles to the ground instead of floating.
		local Walk = State.Tracks and State.Tracks.Walk
		local Flapping = Hover.SyncToFlap and Walk and Walk.IsPlaying and Walk.Length > 0
		local Bob
		if Flapping then
			local Period = Walk.Length / math.max(1, Hover.FlapsPerLoop or 1)
			Bob = math.cos(2 * math.pi * ((Walk.TimePosition % Period) / Period)) * (Hover.Amplitude or 0.3)
		elseif Hover.SyncToFlap then
			Bob = 0
		else
			State.HoverPhase = State.HoverPhase or math.random() * math.pi * 2
			Bob = math.sin(os.clock() * (Hover.Speed or 2.5) + State.HoverPhase) * (Hover.Amplitude or 0.3)
		end
		local WantLift = (not Hover.SyncToFlap or Flapping) and (Hover.Lift or 0) or 0
		State.HoverLift = (State.HoverLift or WantLift) + (WantLift - (State.HoverLift or WantLift)) * math.min(1, Dt * 6)
		Hop += State.HoverLift + Bob
	end

	local At = Vector3.new(Flat.X, State.Y + State.FootOffset * Pop + Hop, Flat.Z)
	State.Model:PivotTo(CFrame.lookAt(At, At + State.Look))

	-- ANIMATION, with a buffer so it never flickers: starts walking above 0.9 studs/s, stops below 0.35.
	-- The Walk animation plays faster or slower to match the actual speed (smoothed).
	if State.Walking then
		State.Walking = Speed > 0.35
	else
		State.Walking = Speed > 0.9
	end
	State.AnimSpeed = (State.AnimSpeed or 1) + ((math.clamp(Speed / (Follow.WalkAnimSpeed or 8), 0.6, 1.9)) - (State.AnimSpeed or 1)) * math.min(1, Dt * 6)
	if State.ReactUntil and os.clock() < State.ReactUntil then
		-- the Pet reaction is playing
	elseif InWater then
		SetAnim(State, "Swim", math.clamp(0.7 + Speed / 12, 0.7, 1.5))
	elseif State.Walking and EggConfig.Pets[State.PetId] and EggConfig.Pets[State.PetId].FlapSpeed then
		-- A FLYER (v3.9.444 - the Owl) flaps at one steady pace, never sped up to match its ground speed:
		-- a bird running to keep up reads as frantic wings, not as a faster bird.
		SetAnim(State, "Walk", EggConfig.Pets[State.PetId].FlapSpeed)
	elseif State.Walking then
		-- Matched to the Dog's rhythm by loop length (Track.Length is 0 until the animation has loaded).
		if not State.Cadence then
			local Track = State.Tracks.Walk
			if Track and Track.Length > 0 then
				local Info = EggConfig.Pets[State.PetId]
				State.Cadence = (Track.Length / (Follow.WalkCycleSeconds or 0.5)) * ((Info and Info.WalkSpeedScale) or 1)
			end
		end
		SetAnim(State, "Walk", State.AnimSpeed * (State.Cadence or 1))
	elseif State.Mode == "Sit" or State.Flying then
		-- v3.9.393: a flyer never stands frozen - its Sit track is the hover loop (the Owl's Sit = Idle hover).
		-- The hover loop at the flyer's steady flap pace too (v3.9.444), so moving and still look alike.
		local FlyInfo = EggConfig.Pets[State.PetId]
		SetAnim(State, "Sit", FlyInfo and FlyInfo.FlapSpeed or nil)
	else
		SetAnim(State, nil)
	end

	-- PETTING PROMPT (own pets): above the pet whenever petting is ready - walking, slowing down or still
	-- (v3.9.509) [Marc: "complete stop is very annoying for some players ... pet them at whenever stage they're
	-- running" -> "Pet any time: walking, slowing down or standing still. Only swimming and boat rides still
	-- hide it."]. It used to need the pet sitting and its owner standing still. Not in the sea, not while it waits
	-- for its owner off a boat (State.Waiting), not mid-pet. Not while an egg is hatching either (v3.9.512)
	-- [Marc: "while you are hatching you should not be able to pet"] - the new pet joins you mid-hatch.
	if State.Prompt then
		State.PromptAt.WorldPosition = At + Vector3.new(0, State.Height - State.FootOffset + 0.6, 0)
		local Ready = (LocalPlayer:GetAttribute(EggConfig.PettingReadyAttribute) or 0) <= ServerNow()
		local Hatching = EggOpenController ~= nil and EggOpenController.IsPlaying()
		local Show = not State.Waiting and Ready and not PettingBusy and not InWater and not Hatching
		-- FURTHER REACH ON THE MOVE: a follower trails ~11 studs behind a walking owner (measured), past the
		-- 7-stud reach meant for a pet sat at your feet - so walking, it reaches EggConfig.Petting
		-- .PromptDistanceMoving instead.
		local Reach = OwnerMoving and (Petting.PromptDistanceMoving or 16) or (Petting.PromptDistance or 7)
		if State.Prompt.MaxActivationDistance ~= Reach then
			State.Prompt.MaxActivationDistance = Reach
		end
		if State.Prompt.Enabled ~= Show then
			State.Prompt.Enabled = Show
		end
		-- Up, and you within its reach: the other prompts round you give way (see SweepOtherPrompts).
		local Character = LocalPlayer.Character
		local Root = Character and Character:FindFirstChild("HumanoidRootPart")
		if Show and Root and (State.PromptAt.WorldPosition - Root.Position).Magnitude <= State.Prompt.MaxActivationDistance then
			PetPromptLiveNext = true
		end
	end

	-- A HAPPY pet lets out a heart now and then.
	if State.Player == LocalPlayer and LocalPlayer:GetAttribute(EggConfig.HappyUidAttribute) == State.Uid
		and (LocalPlayer:GetAttribute(EggConfig.HappyUntilAttribute) or 0) > ServerNow() then
		if Now - (State.LastHeart or 0) > 1.4 then
			State.LastHeart = Now
			Hearts(At + Vector3.new(0, State.Height - State.FootOffset + 0.2, 0), 1)
		end
	end
end

local function Step(Dt)
	local Now = os.clock()
	-- Last frame's answer from the followers' updates (any one of your pets with its prompt up and in reach).
	PetPromptLive = PetPromptLiveNext
	PetPromptLiveNext = false
	if Now >= NextPromptSweep then
		NextPromptSweep = Now + PROMPT_SWEEP_SECONDS
		SweepOtherPrompts()
	end
	local Camera = workspace.CurrentCamera
	local CameraPos = Camera and Camera.CFrame.Position or Vector3.zero

	-- The ground check ignores every character and every pet.
	local Ignore = { Holder }
	for _, Player in ipairs(Players:GetPlayers()) do
		if Player.Character then
			table.insert(Ignore, Player.Character)
		end
	end
	RayParams.FilterDescendantsInstances = Ignore

	for Player, Pets in pairs(Followers) do
		local Root, Humanoid = OwnerRoot(Player)
		local Owner = Owners[Player]
		if not Owner then
			Owner = {}
			Owners[Player] = Owner
		end
		if Root then
			-- THE TRAIL (v3.9.350): where the owner has walked, newest first, a point every 0.6 studs, about
			-- 40 studs long. Pets walk along it, so they go the way the owner went.
			local Trail = Owner.Trail
			if not Trail then
				Trail = {}
				Owner.Trail = Trail
			end
			local Here = Vector3.new(Root.Position.X, 0, Root.Position.Z)
			if #Trail == 0 or (Trail[1] - Here).Magnitude > 0.6 then
				if #Trail > 0 and (Trail[1] - Here).Magnitude > 20 then
					table.clear(Trail) -- teleported: start a fresh trail
				end
				table.insert(Trail, 1, Here)
				if #Trail > 70 then
					table.remove(Trail)
				end
			end
			-- A jump is the owner's upward speed crossing a threshold (works for every player, not just you).
			local VY = Root.AssemblyLinearVelocity.Y
			if VY > 12 and (Owner.LastVY or 0) <= 12 and not IsSwimming(Player, Humanoid) then
				Owner.JumpAt = Now
			end
			Owner.LastVY = VY
			for _, State in pairs(Pets) do
				if State.Model.Parent then
					local Ok, Err = pcall(StepPet, State, Root, Humanoid, Owner, Dt, Now, CameraPos)
					if not Ok and not State.Warned then
						State.Warned = true
						warn("[PetFollow] " .. tostring(Err))
					end
				end
			end
		end
	end
end

-- The \"ready to pet again\" toast, once per cooldown, when you have a pet following you.
local function WatchPettingReady()
	local Pending = (LocalPlayer:GetAttribute(EggConfig.PettingReadyAttribute) or 0) > ServerNow()
	LocalPlayer:GetAttributeChangedSignal(EggConfig.PettingReadyAttribute):Connect(function()
		if (LocalPlayer:GetAttribute(EggConfig.PettingReadyAttribute) or 0) > ServerNow() then
			Pending = true
		end
	end)
	while true do
		task.wait(1)
		if Pending and (LocalPlayer:GetAttribute(EggConfig.PettingReadyAttribute) or 0) <= ServerNow() then
			Pending = false
			if next(Followers[LocalPlayer] or {}) then
				Toast("Your pet is ready to be petted again!")
			end
		end
	end
end

-- The Happy boost timer on the strip, also after a rejoin or respawn mid-boost.
local function ShowHappyTimer()
	local Left = (LocalPlayer:GetAttribute(EggConfig.HappyUntilAttribute) or 0) - ServerNow()
	if PowerController and PowerController.SetCustomTimer then
		PowerController.SetCustomTimer("PetHappy", Left > 0 and Left or 0, Petting.BoostIcon)
	end
end

local function WatchPlayer(Player)
	Player:GetAttributeChangedSignal(EggConfig.ListAttribute):Connect(function()
		Sync(Player)
	end)
	Player.CharacterAdded:Connect(function()
		task.wait(0.5)
		for _, State in pairs(Followers[Player] or {}) do
			local Root, Humanoid = OwnerRoot(Player)
			if Root then
				Teleport(State, SpotFor(State, Root), OwnerFootY(Root, Humanoid), true)
			end
		end
	end)
	Sync(Player)
end

function PetFollowController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	-- Every prompt in the world, then each new one (see SweepOtherPrompts). Spawned: the first walk of the
	-- workspace is the one big step and must not hold up Start.
	task.spawn(function()
		workspace.DescendantAdded:Connect(TrackPrompt)
		for _, Instance in ipairs(workspace:GetDescendants()) do
			TrackPrompt(Instance)
		end
	end)

	Holder = Instance.new("Folder")
	Holder.Name = "PetFollowers"
	Holder.Parent = workspace

	PowerController = SoftRequire("Powers", "PowerController")
	SwimController = SoftRequire("World", "SwimController")
	BoatController = SoftRequire("Boats", "BoatController")
	EggOpenController = SoftRequire("Pets", "EggOpenController")
	PetRemote = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Pets"):WaitForChild("PetPet", 30)

	Players.PlayerAdded:Connect(WatchPlayer)
	Players.PlayerRemoving:Connect(ClearPlayer)
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(WatchPlayer, Player)
	end

	RunService.Heartbeat:Connect(Step)

	LocalPlayer:GetAttributeChangedSignal(EggConfig.HappyUntilAttribute):Connect(ShowHappyTimer)
	task.delay(3, ShowHappyTimer)
	task.spawn(WatchPettingReady)
end

return PetFollowController
