-- FarmPetsController.luau
-- Pets on the Animal Farm (v3.9.369), drawn on every client for every player from the PetList attribute:
-- they wander inside their owner's pen (the FarmArea part under that island's Animal_Farm_Plot, never
-- inside a FarmAvoid part), pause, sometimes sit. When the server reports a dig for one of YOUR pets
-- (FarmDug), it stops, plays its Pet animation in a puff of dirt, and the reward's icon floats up.
-- Purely visual - FarmService decides every reward. Tuning: FarmConfig.
--
-- API:
--   FarmPetsController.Start()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CONFIG = Shared:WaitForChild("CONFIG")
local EggConfig = require(CONFIG:WaitForChild("Content"):WaitForChild("EggConfig"))
local FarmConfig = require(CONFIG:WaitForChild("Content"):WaitForChild("FarmConfig"))

local FarmPetsController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local Holder = nil
local Farms = {} -- Player -> { [Uid] = State }
local Sleeping = {} -- Player -> true while that farm is beyond the cut-off (see SetFarmAsleep)
local RayParams = RaycastParams.new()
RayParams.FilterType = Enum.RaycastFilterType.Exclude
RayParams.RespectCanCollide = true

local WalkSpeed = 4.5
local DigIcons = {
	Cash = "rbxassetid://94302028312083",
	Gems = "rbxassetid://111201659987970",
	Materials = "rbxassetid://74848446966924",
	Potions = "rbxassetid://117759964132512",
	Jackpot = "rbxassetid://111201659987970",
}

local function GameAssets()
	return ReplicatedStorage:WaitForChild("Assets"):WaitForChild("GAME")
end

-- The owner's pen (v3.9.371): EVERY FarmArea part (green in Studio - where pets may roam) and every
-- FarmAvoid part (red - where they may not) anywhere in that island's farm tile. Add, move or resize them
-- freely. They are made invisible here, so they only ever show while editing.
local function FindPen(Player)
	local Game = workspace:FindFirstChild("GAME")
	local Plots = Game and Game:FindFirstChild("Plots")
	local Mine = Plots and Plots:FindFirstChild(Player.Name)
	local Land = Mine and Mine:FindFirstChild("Land")
	local Tile = Land and Land:FindFirstChild(FarmConfig.FarmTile)
	if not Tile then
		return nil
	end
	local Areas, Avoid, Total = {}, {}, 0
	for _, Part in ipairs(Tile:GetDescendants()) do
		if Part:IsA("BasePart") then
			if Part.Name == FarmConfig.AreaPartName then
				Part.Transparency = 1
				table.insert(Areas, Part)
				Total += Part.Size.X * Part.Size.Z
			elseif Part.Name == FarmConfig.AvoidPartName then
				Part.Transparency = 1
				table.insert(Avoid, Part)
			end
		end
	end
	if #Areas == 0 then
		return nil
	end
	-- The pen's floor: the ground under the biggest green area's centre (its own height doesn't matter).
	local Biggest = Areas[1]
	for _, Area in ipairs(Areas) do
		if Area.Size.X * Area.Size.Z > Biggest.Size.X * Biggest.Size.Z then
			Biggest = Area
		end
	end
	return { Areas = Areas, Avoid = Avoid, Total = Total, Area = Biggest, FloorFrom = Biggest }
end

local function Inside(Part, Point)
	local Local = Part.CFrame:PointToObjectSpace(Point)
	local Half = Part.Size / 2
	return math.abs(Local.X) <= Half.X and math.abs(Local.Z) <= Half.Z
end

-- A spot inside one of the green areas (bigger areas picked more often) and outside every red one.
local function PickArea(Pen)
	local Roll = math.random() * Pen.Total
	for _, Area in ipairs(Pen.Areas) do
		Roll -= Area.Size.X * Area.Size.Z
		if Roll <= 0 then
			return Area
		end
	end
	return Pen.Areas[1]
end

-- BLOCKED (v3.9.374): inside a red FarmAvoid part, OR standing on something raised above the pen's floor
-- - a building, the silo, a rock, a fence. The ground check means pets avoid every solid object on the
-- island by themselves, not only the ones with a red part over them. (GroundY is defined below.)
local GroundAt
local RaisedLimit = 1.8 -- studs above the pen floor that count as "on top of something"

local function Blocked(Pen, Point)
	for _, Avoid in ipairs(Pen.Avoid) do
		if Inside(Avoid, Point) then
			return true
		end
	end
	if GroundAt and Pen.Floor then
		local Y = GroundAt(Point, Pen.Floor)
		if Y - Pen.Floor > RaisedLimit then
			return true
		end
	end
	return false
end

-- The straight walk from From to To crosses no red zone (checked every 1.5 studs).
local function PathClear(Pen, From, To)
	local Delta = Vector3.new(To.X - From.X, 0, To.Z - From.Z)
	local Steps = math.max(1, math.ceil(Delta.Magnitude / 1.5))
	for Step = 1, Steps do
		if Blocked(Pen, From + Delta * (Step / Steps)) then
			return false
		end
	end
	return true
end

-- From = where the pet is now (optional): the spot must be reachable without crossing a red zone.
local function RandomSpot(Pen, From)
	for _ = 1, 30 do
		local Area = PickArea(Pen)
		local Half = Area.Size / 2
		local Point = Area.CFrame:PointToWorldSpace(Vector3.new((math.random() * 2 - 1) * Half.X, 0, (math.random() * 2 - 1) * Half.Z))
		if not Blocked(Pen, Point) and (not From or PathClear(Pen, From, Point)) then
			return Point
		end
	end
	return From or Pen.Area.Position
end

local function GroundY(Point, FallbackY)
	local Hit = workspace:Raycast(Vector3.new(Point.X, FallbackY + 40, Point.Z), Vector3.new(0, -100, 0), RayParams)
	return Hit and Hit.Position.Y or FallbackY
end
GroundAt = GroundY

-- The floor height of a pen, measured once: the most common ground height across a few samples in the
-- green areas, so a building at the centre can't skew it.
local function MeasureFloor(Pen)
	local Heights = {}
	for _ = 1, 15 do
		local Area = Pen.Areas[math.random(1, #Pen.Areas)]
		local Half = Area.Size / 2
		local Point = Area.CFrame:PointToWorldSpace(Vector3.new((math.random() * 2 - 1) * Half.X, 0, (math.random() * 2 - 1) * Half.Z))
		table.insert(Heights, GroundY(Point, Area.Position.Y))
	end
	table.sort(Heights)
	return Heights[math.ceil(#Heights / 2)]
end

local function LoadTracks(Pet, PetId)
	local Tracks = {}
	local Folder = Pet:FindFirstChild("Animations")
	local Controller = Pet:FindFirstChildWhichIsA("AnimationController", true) or Pet:FindFirstChildWhichIsA("Humanoid", true)
	if not (Folder and Controller) then
		return Tracks
	end
	local Info = EggConfig.Pets[PetId]
	local WalkSource = nil
	if Info and Info.WalkFrom then
		local Donor = EggConfig.FindPetModel(GameAssets(), Info.WalkFrom)
		local DonorFolder = Donor and Donor:FindFirstChild("Animations")
		WalkSource = DonorFolder and DonorFolder:FindFirstChild("Walk")
	end
	local Animator = Controller:FindFirstChildOfClass("Animator") or Instance.new("Animator")
	Animator.Parent = Controller
	for _, Name in ipairs({ "Walk", "Sit", "Pet" }) do
		local Animation = (Name == "Walk" and WalkSource) or Folder:FindFirstChild(Name)
		if Animation and Animation:IsA("Animation") then
			local Ok, Track = pcall(function()
				return Animator:LoadAnimation(Animation)
			end)
			if Ok and Track then
				Track.Looped = Name ~= "Pet"
				Track.Priority = (Name == "Pet" and Enum.AnimationPriority.Action) or (Name == "Sit" and Enum.AnimationPriority.Idle) or Enum.AnimationPriority.Movement
				Tracks[Name] = Track
			end
		end
	end
	return Tracks
end

local function SetAnim(State, Name)
	if State.Anim == Name then
		return
	end
	if State.Anim and State.Tracks[State.Anim] then
		State.Tracks[State.Anim]:Stop(0.25)
	end
	State.Anim = Name
	if Name and State.Tracks[Name] then
		State.Tracks[Name]:Play(0.25)
		-- A pet's own pace: a flyer's FlapSpeed for both its flying and hover loops (v3.9.444 - the Owl),
		-- otherwise its WalkSpeedScale on the walk.
		local Info = EggConfig.Pets[State.PetId]
		local Pace = Info and (Info.FlapSpeed or (Name == "Walk" and Info.WalkSpeedScale))
		if Pace then
			State.Tracks[Name]:AdjustSpeed(Pace)
		end
	end
end

local function Spawn(Player, Uid, PetId, Pen)
	if not Pen.Floor then
		Pen.Floor = MeasureFloor(Pen)
	end
	local Template = EggConfig.FindPetModel(GameAssets(), PetId)
	if not Template then
		return nil
	end
	local Pet = Template:Clone()
	Pet.Name = "Farm_" .. Player.Name .. "_" .. Uid
	local Root = Pet:FindFirstChild("HumanoidRootPart") or Pet.PrimaryPart or Pet:FindFirstChildWhichIsA("BasePart", true)
	for _, Part in ipairs(Pet:GetDescendants()) do
		if Part:IsA("BasePart") then
			Part.CanCollide = false
			Part.CanQuery = false
			Part.CanTouch = false
			Part.Massless = true
			Part.Anchored = Part == Root
		elseif Part:IsA("LuaSourceContainer") then
			Part:Destroy()
		end
	end
	Pet.PrimaryPart = Root
	local Box, Size = Pet:GetBoundingBox()
	local FootOffset = Pet:GetPivot().Y - (Box.Y - Size.Y / 2)
	Pet.Parent = Holder
	local Start = RandomSpot(Pen)
	local State = {
		Uid = Uid,
		PetId = PetId,
		Model = Pet,
		Tracks = LoadTracks(Pet, PetId),
		-- A FLYING pet (FlyHeight on the model - the Owl) never stands frozen: see the anim choice below.
		Flying = Template:GetAttribute("FlyHeight") ~= nil,
		FootOffset = FootOffset,
		Height = Size.Y,
		Pos = Vector3.new(Start.X, GroundY(Start, Pen.Area.Position.Y), Start.Z),
		Look = Vector3.new(math.random() - 0.5, 0, math.random() - 0.5).Unit,
		Pen = Pen,
		Target = nil,
		WaitUntil = os.clock() + math.random() * 3,
		SitUntil = 0,
		BusyUntil = 0,
	}
	return State
end

local function Despawn(State)
	State.Model:Destroy()
end

local function Wanted(Player)
	local List = {}
	local Raw = Player:GetAttribute(EggConfig.ListAttribute)
	if type(Raw) == "string" then
		for Item in Raw:gmatch("[^,]+") do
			local Uid, PetId, Place = Item:match("^(%d+):([^:]+):?(.*)$")
			if Uid and Place == "Farm" and EggConfig.Pets[PetId] then
				List[tonumber(Uid)] = PetId
			end
		end
	end
	return List
end

local function Sync(Player)
	local Have = Farms[Player] or {}
	Farms[Player] = Have
	local Want = Wanted(Player)
	local Pen = next(Want) and FindPen(Player) or nil
	for Uid, State in pairs(Have) do
		if Want[Uid] ~= State.PetId or not Pen then
			Despawn(State)
			Have[Uid] = nil
		end
	end
	if Pen then
		for Uid, PetId in pairs(Want) do
			if not Have[Uid] then
				Have[Uid] = Spawn(Player, Uid, PetId, Pen)
			end
		end
	end
end

-- A dig, seen: stop, Pet animation, dirt, and the reward's icon floating up.
local function ShowDig(State, Kind)
	State.BusyUntil = os.clock() + 1.6
	State.Target = nil
	SetAnim(State, nil)
	local Track = State.Tracks.Pet
	if Track then
		Track:Play(0.1)
	end
	local At = State.Pos + State.Look * 0.8
	local Part = Instance.new("Part")
	Part.Anchored = true
	Part.CanCollide = false
	Part.CanQuery = false
	Part.CanTouch = false
	Part.Transparency = 1
	Part.Size = Vector3.new(0.2, 0.2, 0.2)
	Part.CFrame = CFrame.new(At)
	Part.Parent = Holder
	Debris:AddItem(Part, 3)
	local Dirt = Instance.new("ParticleEmitter")
	Dirt.Texture = "rbxasset://textures/particles/smoke_main.dds"
	Dirt.Color = ColorSequence.new(Color3.fromRGB(130, 95, 60))
	Dirt.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4), NumberSequenceKeypoint.new(1, 1.1) })
	Dirt.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
	Dirt.Lifetime = NumberRange.new(0.5, 0.8)
	Dirt.Speed = NumberRange.new(3, 6)
	Dirt.SpreadAngle = Vector2.new(50, 50)
	Dirt.EmissionDirection = Enum.NormalId.Top
	Dirt.Acceleration = Vector3.new(0, -12, 0)
	Dirt.Enabled = false
	Dirt.Parent = Part
	Dirt:Emit(14)
	-- The icon, rising and fading above the pet.
	local Board = Instance.new("BillboardGui")
	Board.Size = UDim2.fromScale(1.8, 1.8)
	Board.StudsOffset = Vector3.new(0, State.Height + 0.5, 0)
	Board.AlwaysOnTop = true
	Board.Adornee = Part
	Board.Parent = Part
	local Icon = Instance.new("ImageLabel")
	Icon.BackgroundTransparency = 1
	Icon.Size = UDim2.fromScale(1, 1)
	Icon.Image = DigIcons[Kind] or DigIcons.Cash
	Icon.Parent = Board
	local Scale = Instance.new("UIScale")
	Scale.Scale = 0.2
	Scale.Parent = Icon
	TweenService:Create(Scale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = Kind == "Jackpot" and 1.4 or 1 }):Play()
	TweenService:Create(Board, TweenInfo.new(1.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { StudsOffset = Vector3.new(0, State.Height + 3, 0) }):Play()
	task.delay(1, function()
		TweenService:Create(Icon, TweenInfo.new(0.6), { ImageTransparency = 1 }):Play()
	end)
end

-- DISTANCE CUT-OFF (v3.9.394) [Marc: "yes add the distance cut off"]. Every client used to step EVERY farm
-- pet on EVERY island each frame - up to 6 farms x 9 pets, ~3 raycasts each - though islands sit far apart
-- and a far farm can't be seen. A farm further than FarmConfig.CullDistance from the camera now SLEEPS: its
-- pets are not stepped and their animations are frozen (speed 0) where they stand; nearer than
-- CullDistance - CullMargin it wakes and carries on. The gap stops a camera on the line from flickering.
local function SetFarmAsleep(Pets, Asleep)
	for _, State in pairs(Pets) do
		for _, Track in pairs(State.Tracks) do
			if Track.IsPlaying then
				Track:AdjustSpeed(Asleep and 0 or 1)
			end
		end
	end
end

local function FarmIsNear(Pets, Asleep, CameraAt)
	local _, Any = next(Pets)
	local Area = Any and Any.Pen and Any.Pen.Area
	if not (Area and Area.Parent) then
		return true
	end
	local Limit = tonumber(FarmConfig.CullDistance) or 250
	if Asleep then
		Limit -= tonumber(FarmConfig.CullMargin) or 30
	end
	return (Area.Position - CameraAt).Magnitude <= Limit
end

local function StepPet(State, Dt, Now)
	if Now < State.BusyUntil then
		-- digging: stay put
	elseif State.Target then
		local Flat = Vector3.new(State.Pos.X, 0, State.Pos.Z)
		local Goal = Vector3.new(State.Target.X, 0, State.Target.Z)
		local Delta = Goal - Flat
		if Delta.Magnitude < 0.5 then
			State.Target = nil
			State.WaitUntil = Now + 2 + math.random() * 4
			if math.random() < 0.35 then
				State.SitUntil = Now + 5 + math.random() * 6
				State.WaitUntil = State.SitUntil
			end
		else
			local Dir = Delta.Unit
			State.Look = State.Look:Lerp(Dir, math.min(1, Dt * 6))
			State.Look = Vector3.new(State.Look.X, 0, State.Look.Z).Unit
			Flat += Dir * math.min(Delta.Magnitude, WalkSpeed * Dt)
			local Y = GroundY(Flat, State.Pos.Y)
			State.Pos = Vector3.new(Flat.X, State.Pos.Y + (Y - State.Pos.Y) * math.min(1, Dt * 12), Flat.Z)
		end
	elseif Now >= State.WaitUntil then
		State.Target = RandomSpot(State.Pen, State.Pos)
	end

	local Anim = nil
	if Now < State.BusyUntil then
		Anim = nil
	elseif State.Target then
		Anim = "Walk"
	elseif Now < State.SitUntil then
		Anim = "Sit"
	end
	-- v3.9.393 [Marc: "for a flying pet it should always flap its wings"]. A ground pet with nothing to do
	-- stands still; a flyer hovers, and its "Sit" track IS the hover (the Owl's Sit = its Idle hover loop).
	if Anim == nil and State.Flying then
		Anim = "Sit"
	end
	SetAnim(State, Anim)
	local At = State.Pos + Vector3.new(0, State.FootOffset, 0)
	-- HOVER (v3.9.441): EggConfig.Pets[id].Hover floats and bobs the pet, as on its followers.
	local Info = EggConfig.Pets[State.PetId]
	local Hover = Info and Info.Hover
	if Hover then
		-- SyncToFlap (v3.9.442): bob on the wingbeats, from the Walk track's clock; settle when not flapping.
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
		At += Vector3.new(0, State.HoverLift + Bob, 0)
	end
	State.Model:PivotTo(CFrame.lookAt(At, At + State.Look))
end

function FarmPetsController.Start()
	if IsStarted then
		return
	end
	IsStarted = true
	Holder = Instance.new("Folder")
	Holder.Name = "FarmPets"
	Holder.Parent = workspace

	local function Watch(Player)
		Player:GetAttributeChangedSignal(EggConfig.ListAttribute):Connect(function()
			Sync(Player)
		end)
		Sync(Player)
	end
	Players.PlayerAdded:Connect(Watch)
	Players.PlayerRemoving:Connect(function(Player)
		for _, State in pairs(Farms[Player] or {}) do
			Despawn(State)
		end
		Farms[Player] = nil
		Sleeping[Player] = nil
	end)
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(Watch, Player)
	end
	-- Islands load after players join: retry the ones whose pen wasn't there yet.
	task.spawn(function()
		while true do
			task.wait(3)
			for _, Player in ipairs(Players:GetPlayers()) do
				local Want = Wanted(Player)
				local Have = Farms[Player] or {}
				local Missing = false
				for Uid in pairs(Want) do
					if not Have[Uid] then
						Missing = true
					end
				end
				if Missing then
					Sync(Player)
				end
			end
		end
	end)

	local DigRemote = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Pets"):WaitForChild("FarmDug", 30)
	if DigRemote then
		DigRemote.OnClientEvent:Connect(function(Uid, Kind)
			local State = Farms[LocalPlayer] and Farms[LocalPlayer][tonumber(Uid)]
			if State then
				ShowDig(State, Kind)
			end
		end)
	end

	RunService.Heartbeat:Connect(function(Dt)
		local Ignore = { Holder }
		for _, Player in ipairs(Players:GetPlayers()) do
			if Player.Character then
				table.insert(Ignore, Player.Character)
			end
		end
		local Followers = workspace:FindFirstChild("PetFollowers")
		if Followers then
			table.insert(Ignore, Followers)
		end
		RayParams.FilterDescendantsInstances = Ignore
		local Now = os.clock()
		local Camera = workspace.CurrentCamera
		local CameraAt = Camera and Camera.CFrame.Position
		for Player, Pets in pairs(Farms) do
			local WasAsleep = Sleeping[Player] == true
			local Near = not CameraAt or FarmIsNear(Pets, WasAsleep, CameraAt)
			if Near == WasAsleep then
				Sleeping[Player] = not Near or nil
				SetFarmAsleep(Pets, not Near)
			end
			if not Near then
				continue
			end
			for _, State in pairs(Pets) do
				if State.Model.Parent then
					local Ok, Err = pcall(StepPet, State, Dt, Now)
					if not Ok and not State.Warned then
						State.Warned = true
						warn("[FarmPets] " .. tostring(Err))
					end
				end
			end
		end
	end)
end

return FarmPetsController
