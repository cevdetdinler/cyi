-- BoatService.luau
-- Boats: preparing the models, spawning, seats, purchases, and taking a beached hull away.
--
-- THE SERVER DOES NOT DRIVE ANYTHING. It builds the boat, bolts three BodyMovers to the Root and
-- hands NETWORK OWNERSHIP to whoever is in the Driver seat - from then on that player's client
-- integrates the movement and Roblox replicates the result. Everything here is setup, authority and
-- cleanup; the feel lives in BoatController.
--
-- API:
--   BoatService.Start()
--   BoatService.GrantBoat(Player, BoatName) -> boolean   (used by the Robux reward path)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ServerRoot = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerRoot:WaitForChild("RIVET")

local BoatConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BoatConfig"))
local DevModeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("DevModeConfig"))
local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local InventoryService = require(script.Parent.Parent:WaitForChild("Inventory"):WaitForChild("InventoryService"))

local BoatService = {}

local StoreKey = "BoatsOwned"
local Remotes = nil
local AssetFolder = nil
local WorldFolder = nil
local SeaLevelY = BoatConfig.SeaLevelFallbackY
local SeatConnections = {}
local IsStarted = false

local function GetOwned(Player)
	-- `or {}` is not defensive noise: RIVET never calls Profile:Reconcile, so this key reads nil for
	-- every profile saved before it existed. See the note on it in PlayerDataTemplate.
	return GameStore.Get(Player, StoreKey) or {}
end

local function WriteOwned(Player, Owned)
	GameStore.Set(Player, StoreKey, Owned)
	-- Set alone replicates as a DIFF patch, which is not enough for a table the menu re-reads whole.
	GameStore.Sync(Player, StoreKey)
end

-- Welds every model once, at start, so a spawn is a plain Clone with nothing left to assemble.
--
-- ROOT IS ROTATED FIRST, THEN WELDED. A WeldConstraint locks in whatever offset exists at the moment
-- it is made, so turning the Root before welding leaves the hull exactly where it was drawn while
-- making Root.LookVector genuinely point at the BOW. Every piece of movement maths downstream can
-- then use Root.CFrame directly, with no per-boat correction to forget - which is why
-- YawOffsetDegrees is applied here and nowhere else.
--
-- MASSLESS, unlike the game this is ported from. It welds hulls at their authored mass, which works
-- for its boats but makes the movers' forces a function of whatever Marc imports next - a 58 stud
-- pirate ship could out-weigh the float force and simply sink. Acceleration FEEL comes from the input
-- lerp in BoatController rather than from inertia, so dropping the mass costs nothing and makes every
-- future model behave the same.
-- THE WHEEL IS THE ONE PART THAT IS NOT WELDED DOWN. A Motor6D holds it to the Root instead, because a
-- WeldConstraint is rigid by definition and a steering wheel that cannot turn is just scenery. The
-- offset is baked into C0 the moment the joint is made - the same trick the welds above rely on - so
-- the wheel keeps exactly the pose the model was drawn with, and the clients only ever add rotation on
-- top of it.
--
-- WHICH WAY THE WHEEL TURNS IS A PROPERTY OF THE MODEL, NOT A CONSTANT. It spins about its own local X
-- axis, and on these two imports that axis points at the BOW on one hull and at the STERN on the other -
-- so a hardcoded sign would have the pirate ship's wheel winding the wrong way on every turn. It is
-- measured here once, AFTER the yaw offset has been applied (before that the axis is meaningless, for
-- the same reason Root.LookVector is), and left on the part for the clients to read.
local function PrepareWheel(Root, Wheel)
	-- The driver is welded on a couple of studs away with their character still solid. A wheel sweeping
	-- through them would shove the hull about, and nobody stands on a steering wheel.
	Wheel.CanCollide = false

	local Axis = Root.CFrame:VectorToObjectSpace(Wheel.CFrame.RightVector)
	Wheel:SetAttribute("WheelSign", Axis.Z >= 0 and 1 or -1)

	for _, Existing in ipairs(Wheel:GetChildren()) do
		if Existing:IsA("WeldConstraint") or Existing:IsA("Motor6D") then
			Existing:Destroy()
		end
	end

	local Motor = Instance.new("Motor6D")
	Motor.Name = BoatConfig.WheelMotorName
	Motor.Part0 = Root
	Motor.Part1 = Wheel
	Motor.C0 = Root.CFrame:ToObjectSpace(Wheel.CFrame)
	Motor.Parent = Root
end

local function PrepareAssets()
	for _, Model in ipairs(AssetFolder:GetChildren()) do
		local Entry = BoatConfig.Get(Model.Name)
		local Root = Model:FindFirstChild(BoatConfig.RootName)

		if not Entry then
			warn(string.format("[Boats] %q has no BoatConfig entry, skipped", Model.Name))
			continue
		end
		if not (Root and Root:IsA("BasePart")) then
			warn(string.format("[Boats] %q has no %q part, skipped", Model.Name, BoatConfig.RootName))
			continue
		end

		Model.PrimaryPart = Root
		Root.CFrame = CFrame.new(Root.Position)
			* CFrame.Angles(0, math.rad(tonumber(Entry.YawOffsetDegrees) or 0), 0)

		local Wheel = Model:FindFirstChild(BoatConfig.WheelPartName)

		for _, Part in ipairs(Model:GetDescendants()) do
			if Part:IsA("BasePart") and Part ~= Root and Part ~= Wheel then
				Part.Anchored = false
				Part.Massless = true
				if not Part:FindFirstChildOfClass("WeldConstraint") then
					local Weld = Instance.new("WeldConstraint")
					Weld.Part0 = Part
					Weld.Part1 = Root
					Weld.Parent = Part
				end
			end
		end

		if Wheel and Wheel:IsA("BasePart") then
			Wheel.Anchored = false
			Wheel.Massless = true
			PrepareWheel(Root, Wheel)
		end

		Root.Anchored = false
	end
end

local function DestroyBoatFor(Player)
	local Existing = WorldFolder:FindFirstChild(Player.Name)
	if Existing then
		Existing:Destroy()
	end
end

-- ONE BOAT PER PLAYER, named after them. That name is also how every lookup finds it, so spawning a
-- second boat replaces the first rather than leaving one adrift with nobody able to reach it.
local function SpawnBoat(Player, BoatName, Frame)
	DestroyBoatFor(Player)

	local Template = AssetFolder:FindFirstChild(BoatName)
	if not Template then
		return nil
	end

	local Boat = Template:Clone()
	Boat.Name = Player.Name
	Boat:SetAttribute("Type", BoatName)

	local Owner = Boat:FindFirstChild("Owner")
	if Owner then
		Owner.Value = Player
	end

	Boat.Parent = WorldFolder

	-- Emitters OFF on arrival. The asset ships with them enabled, so a boat parked at the dock churned
	-- water from the moment it spawned - and the client only ever touches them once someone has taken
	-- the wheel, so nothing would have switched them off on its own.
	--
	-- Server side deliberately: this replicates, so the boat looks parked to everyone rather than only
	-- to whoever happens to be driving.
	for _, Descendant in ipairs(Boat:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			Descendant.Enabled = false
		end
	end

	-- Dropped onto the waterline whatever height the dock is at, plus the hull's ride height - Root is
	-- pinned to that same plane a few lines down, so spawning at sea level and pinning higher would
	-- make every boat visibly jump on spawn.
	local FloatY = BoatConfig.GetFloatY(BoatName)
	local Position = Vector3.new(Frame.Position.X, FloatY, Frame.Position.Z)
	local Look = Frame.LookVector
	local Flat = Vector3.new(Look.X, 0, Look.Z)
	if Flat.Magnitude < 0.001 then
		Flat = Vector3.new(0, 0, -1)
	end
	Boat:PivotTo(CFrame.lookAt(Position, Position + Flat.Unit))

	local Root = Boat.PrimaryPart

	-- Y ONLY. The hull is free to slide across the surface and is held at it, which is the whole of
	-- the flotation model - there is no buoyancy anywhere in this system.
	local Float = Instance.new("BodyPosition")
	Float.Name = "BoatFloat"
	Float.Position = Vector3.new(Root.Position.X, FloatY, Root.Position.Z)
	Float.MaxForce = Vector3.new(0, 1, 0) * BoatConfig.FloatForce
	Float.Parent = Root

	local Gyro = Instance.new("BodyGyro")
	Gyro.Name = "BoatGyro"
	Gyro.CFrame = Root.CFrame
	Gyro.MaxTorque = Vector3.new(1, 1, 1) * math.huge
	Gyro.P *= BoatConfig.GyroPMultiplier
	Gyro.Parent = Root

	-- X and Z only, so thrust can never fight the float.
	local Velocity = Instance.new("BodyVelocity")
	Velocity.Name = "BoatVelocity"
	Velocity.Velocity = Vector3.zero
	Velocity.MaxForce = Vector3.new(BoatConfig.ThrustForce, 0, BoatConfig.ThrustForce)
	Velocity.P *= BoatConfig.VelocityPMultiplier
	Velocity.Parent = Root

	Root:SetNetworkOwner(Player)

	return Boat
end

-- Whoever is in the Driver seat simulates the boat. Re-resolved on every seat change rather than set
-- once at spawn, or a passenger taking the wheel would keep steering someone else's simulation.
local function RefreshNetworkOwner(Boat)
	local Seats = Boat:FindFirstChild(BoatConfig.SeatsFolderName)
	local Driver = Seats and Seats:FindFirstChild(BoatConfig.DriverSeatName)
	local Motor = Driver and Driver:FindFirstChildOfClass("Motor6D")
	local Root = Boat.PrimaryPart
	if not Root then
		return
	end

	local Occupant = Motor and Motor.Part1
	local Player = Occupant and Players:GetPlayerFromCharacter(Occupant.Parent)
	local Owner = Boat:FindFirstChild("Owner")

	pcall(function()
		Root:SetNetworkOwner(Player or (Owner and Owner.Value) or nil)
	end)
end

local function ClearSeatConnection(Seat)
	if SeatConnections[Seat] then
		SeatConnections[Seat]:Disconnect()
		SeatConnections[Seat] = nil
	end
end

local function SitInSeat(Player, Seat)
	if typeof(Seat) ~= "Instance" or not Seat:IsA("BasePart") then
		return false
	end
	if not Seat:IsDescendantOf(WorldFolder) then
		return false
	end

	local Occupant = Seat:FindFirstChild("Occupant")
	local Character = Player.Character
	local Root = Character and Character.PrimaryPart
	local Humanoid = Character and Character:FindFirstChildOfClass("Humanoid")
	if not (Occupant and Root and Humanoid) or Occupant.Value then
		return false
	end

	local Boat = Seat.Parent and Seat.Parent.Parent
	if not Boat then
		return false
	end

	-- ONLY THE OWNER STEERS. The game this came from has a whole permission system so friends can
	-- drive your boat; Timberlike has no permissions layer, so the simple rule applies and anyone may
	-- still take a passenger seat.
	if Seat.Name == BoatConfig.DriverSeatName then
		local Owner = Boat:FindFirstChild("Owner")
		local OwnerPlayer = (Owner and Owner:IsA("ObjectValue")) and Owner.Value or nil

		-- FAILS CLOSED (v3.8.58). This used to skip the test entirely when Owner was missing or unset,
		-- which is a fail-OPEN default on the one seat that is not shared - it happened to be safe only
		-- because SpawnBoat always sets it and both templates carry one. SpawnBoat also NAMES the hull
		-- after its owner, so there is a second fact to fall back on rather than waving the request
		-- through.
		if OwnerPlayer then
			if OwnerPlayer ~= Player then
				return false
			end
		elseif Boat.Name ~= Player.Name then
			return false
		end
	end

	Occupant.Value = Character
	ClearSeatConnection(Seat)
	SeatConnections[Seat] = Character.Destroying:Connect(function()
		Occupant.Value = nil
		ClearSeatConnection(Seat)
	end)

	local Motor = Seat:FindFirstChildOfClass("Motor6D")
	if not Motor then
		Motor = Instance.new("Motor6D")
		Motor.Name = "Motor6D"
		Motor.Part0 = Seat
		Motor.Parent = Seat
	end

	Root.CFrame = Seat.CFrame
	Motor.Part1 = Root

	-- PlatformStand rather than a real Seat: the character is welded on, so its own movement must stop
	-- fighting the weld, and AutoRotate would spin it against the hull every time the boat turns.
	Humanoid.PlatformStand = true
	Humanoid.AutoRotate = false

	RefreshNetworkOwner(Boat)
	return true
end

local function ExitSeat(Player, Seat)
	if typeof(Seat) ~= "Instance" or not Seat:IsA("BasePart") then
		return
	end

	local Character = Player.Character
	local Humanoid = Character and Character:FindFirstChildOfClass("Humanoid")
	if Humanoid then
		Humanoid.PlatformStand = false
		Humanoid.AutoRotate = true
	end

	local Occupant = Seat:FindFirstChild("Occupant")
	if not Occupant or Occupant.Value ~= Character then
		return
	end

	Occupant.Value = nil
	ClearSeatConnection(Seat)

	local Motor = Seat:FindFirstChildOfClass("Motor6D")
	if Motor then
		Motor.Part1 = nil
	end

	local Boat = Seat.Parent and Seat.Parent.Parent
	if not Boat then
		return
	end

	if Seat.Name == BoatConfig.DriverSeatName then
		-- Everyone else is simulating this boat from the driver's last move vector, and would sail it
		-- into the horizon on their own screen without this.
		for _, Other in ipairs(Players:GetPlayers()) do
			if Other ~= Player then
				Remotes.StopBoat:FireClient(Other, Player, Boat.Name)
			end
		end
	end

	RefreshNetworkOwner(Boat)
end

function BoatService.GrantBoat(Player, BoatName)
	local Entry = BoatConfig.Get(BoatName)
	if not Entry then
		return false
	end

	local Owned = GetOwned(Player)
	if Owned[BoatName] then
		return true
	end

	-- A TABLE, not `true`, so per-boat state can be added later without a migration.
	Owned[BoatName] = {}
	WriteOwned(Player, Owned)
	return true
end

local function OnPurchaseBoat(Player, BoatName)
	local Entry = BoatConfig.Get(BoatName)
	if not Entry then
		return
	end

	local Owned = GetOwned(Player)
	if Owned[BoatName] then
		return
	end

	-- A GAMEPASS BOAT. Owning the pass is the whole transaction: the client prompts it, and when the
	-- purchase lands it fires this again so the boat is written to the profile.
	--
	-- Ownership is asked of PurchaseManager, never taken from the client - a forged call gets the same
	-- answer as an honest one, which is "do you own it", and nothing is spent either way.
	if Entry.Currency == "Pass" then
		local PassName = Entry.PassName or Entry.Price
		local Ok, HasPass = pcall(function()
			local Server = game:GetService("ServerScriptService"):FindFirstChild("Server")
			local Rivet = Server and Server:FindFirstChild("RIVET")
			local Commerce = Rivet and Rivet:FindFirstChild("Commerce")
			local Module = Commerce and Commerce:FindFirstChild("PurchaseManager")
			if not Module then
				return false
			end
			return require(Module).PlayerOwnsPass(Player, PassName) == true
		end)

		if Ok and HasPass then
			BoatService.GrantBoat(Player, BoatName)
		end
		return
	end

	-- Robux boats are never bought through this path - the receipt is the only thing that may grant
	-- them, and it lands via ProductRewardHandler -> GrantBoat.
	if Entry.Currency ~= "Cash" then
		return
	end

	-- Safe to override unconditionally: the guards above have already returned, so anything reaching
	-- here is a Cash boat and Entry.Price is a number rather than a product name.
	local Price = tonumber(DevModeConfig.Price(Player, Entry.Price))
	if not Price or Price < 0 then
		return
	end

	-- CHARGED BEFORE GRANTING, and the grant only happens if the charge reported success. The client
	-- also checks affordability, but only so the button can be greyed - this is the check that counts.
	local Ok = InventoryService.SpendCurrency(Player, Entry.Currency, Price)
	if not Ok then
		return
	end

	BoatService.GrantBoat(Player, BoatName)
end

-- Hands over every pass-gated boat the player already owns.
--
-- Run on join, so somebody who bought the pass in the shop months ago simply HAS the ship rather than
-- having to walk to the dock and press a button that would tell them they already own it.
local function GrantPassBoats(Player)
	for BoatName, Entry in pairs(BoatConfig.Boats or {}) do
		if Entry.Currency == "Pass" then
			local Owned = GetOwned(Player)
			if not Owned[BoatName] then
				local PassName = Entry.PassName or Entry.Price
				local Ok, HasPass = pcall(function()
					local Server = game:GetService("ServerScriptService"):FindFirstChild("Server")
					local Rivet = Server and Server:FindFirstChild("RIVET")
					local Commerce = Rivet and Rivet:FindFirstChild("Commerce")
					local Module = Commerce and Commerce:FindFirstChild("PurchaseManager")
					if not Module then
						return false
					end
					return require(Module).PlayerOwnsPass(Player, PassName) == true
				end)

				if Ok and HasPass then
					BoatService.GrantBoat(Player, BoatName)
				end
			end
		end
	end
end

local function OnSpawnBoat(Player, BoatName, Dock)
	local Entry = BoatConfig.Get(BoatName)
	if not Entry then
		return nil
	end

	local Owned = GetOwned(Player)
	if not Owned[BoatName] then
		return nil
	end

	-- The dock decides where and which way. Validated as a real dock in the world rather than trusted,
	-- since the client names it.
	local SpawnPos = nil
	if typeof(Dock) == "Instance" and Dock:IsDescendantOf(workspace) then
		SpawnPos = Dock:FindFirstChild("SpawnPos", true)
	end
	if not SpawnPos then
		return nil
	end

	local Frame = SpawnPos:IsA("Attachment") and SpawnPos.WorldCFrame
		or (SpawnPos:IsA("BasePart") and SpawnPos.CFrame)
	if not Frame then
		return nil
	end

	-- THE DOCK PICKS THE PLACE AND THE HEADING, THE SEA PICKS THE HEIGHT - SpawnBoat below does the
	-- second half. SpawnPos is authored as a LOCAL offset from the post, because absolute world
	-- coordinates baked into a plot template are meaningless once the island is built and the tile has
	-- been moved and rotated. It sits at the old moored-boat berth alongside the jetty.
	return SpawnBoat(Player, BoatName, Frame)
end

-- A boat with ground under it has been driven onto land. Taken away rather than left stranded, which
-- is also what stops anyone parking a hull in the middle of their island.
--
-- RespectCanCollide is what makes this cheap: the ocean plane is non-collidable, so the surface the
-- boat is sitting on is never mistaken for the ground beneath it.
--
-- TWO TESTS, and the reasoning for both is written out in BoatConfig next to the numbers. In short: the
-- probe ends at a fixed depth BELOW SEA LEVEL rather than a fixed distance below the root, because a
-- grounded hull rides up and a deep hull rides up further (the PirateShip by 8.03 studs against the
-- Boat's 2.40, so the old fixed five studs could not reach the ground the big ship was parked on); and
-- a hull held above its float height for two checks running is beached whatever the probe says, which
-- is what catches a long ship wedged bow-first on a shore with its middle still over water.
local function RunBeachSweep()
	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Exclude
	Params.FilterDescendantsInstances = { WorldFolder }
	Params.RespectCanCollide = true
	Params.IgnoreWater = true

	while true do
		task.wait(BoatConfig.BeachCheckSeconds)

		for _, Boat in ipairs(WorldFolder:GetChildren()) do
			local Root = Boat:IsA("Model") and Boat.PrimaryPart
			if Root and not Boat:GetAttribute("Beached") then
				local Bottom = SeaLevelY - BoatConfig.BeachProbeBelowSea
				local Result = workspace:Raycast(
					Root.Position,
					Vector3.new(0, -math.max(Root.Position.Y - Bottom, 0), 0),
					Params
				)

				-- ON THE INSTANCE, not in a table keyed by it. A weak-keyed table would drop the count
				-- whenever Lua collected its wrapper even though the boat is still afloat, and a strong
				-- one would hold every hull that has ever sailed.
				local FloatY = BoatConfig.GetFloatY(Boat:GetAttribute("Type"))
				local Lifted = (Root.Position.Y - FloatY) > BoatConfig.BeachLiftStuds
				local Count = Lifted and ((Boat:GetAttribute("LiftedChecks") or 0) + 1) or 0
				Boat:SetAttribute("LiftedChecks", Count)

				if Result or Count >= BoatConfig.BeachLiftChecks then
					Boat:SetAttribute("Beached", true)

					-- Seats go FIRST. Destroying a seat is what the client watches to unweld itself, so
					-- clearing them here is what gets the passengers off before the hull disappears.
					local Seats = Boat:FindFirstChild(BoatConfig.SeatsFolderName)
					if Seats then
						Seats:ClearAllChildren()
					end

					Remotes.BoatFade:FireAllClients(Boat)
					task.delay(BoatConfig.FadeSeconds, function()
						if Boat.Parent then
							Boat:Destroy()
						end
					end)
				end
			end
		end
	end
end

function BoatService.Start()
	if IsStarted or BoatConfig.Enabled == false then
		return
	end
	IsStarted = true

	local Assets = ReplicatedStorage:WaitForChild("Assets"):WaitForChild("GAME")
	AssetFolder = Assets:WaitForChild(BoatConfig.AssetFolderName)

	local World = workspace:WaitForChild("GAME")
	WorldFolder = World:WaitForChild(BoatConfig.WorldFolderName)

	Remotes = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Boats")

	-- Measured, not assumed - the authored plane may move, and the fallback only covers it being gone.
	SeaLevelY = BoatConfig.GetSeaLevelY()

	PrepareAssets()

	Remotes.SpawnBoat.OnServerInvoke = function(Player, BoatName, Dock)
		local Ok, Result = pcall(OnSpawnBoat, Player, BoatName, Dock)
		return Ok and Result or nil
	end

	Remotes.SitInSeat.OnServerInvoke = function(Player, Seat)
		local Ok, Result = pcall(SitInSeat, Player, Seat)
		return Ok and Result or false
	end

	Remotes.ExitSeat.OnServerEvent:Connect(function(Player, Seat)
		pcall(ExitSeat, Player, Seat)
	end)

	Remotes.PurchaseBoat.OnServerEvent:Connect(function(Player, BoatName)
		pcall(OnPurchaseBoat, Player, BoatName)
	end)

	-- PASS BOATS ARE HANDED OVER ON JOIN, so somebody who bought the pass in the shop simply HAS the
	-- ship rather than having to walk to the dock and press a button to be told they already own it.
	--
	-- Spawned per player rather than awaited: PlayerOwnsPass waits for the ownership load, which can
	-- take a moment, and nothing else about joining should queue behind it.
	Players.PlayerAdded:Connect(function(Player)
		task.spawn(GrantPassBoats, Player)
	end)

	-- And for anyone already here when this started - the Studio case, and whoever joins in the same
	-- instant the server boots.
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(GrantPassBoats, Player)
	end

	Remotes.DespawnBoat.OnServerEvent:Connect(function(Player)
		pcall(DestroyBoatFor, Player)
	end)

	-- RELAY ONLY, and only two clamped numbers. Nothing about a boat's POSITION is ever sent: every
	-- client re-runs the same maths from this, so a dropped packet costs a moment of stale steering
	-- rather than a hull snapping across the water.
	Remotes.SyncBoat.OnServerEvent:Connect(function(Player, X, Y)
		X = math.clamp(tonumber(X) or 0, -1, 1)
		Y = math.clamp(tonumber(Y) or 0, -1, 1)

		local Boat = WorldFolder:FindFirstChild(Player.Name)
		if not Boat then
			return
		end

		-- Only the player actually holding the wheel may drive it.
		local Seats = Boat:FindFirstChild(BoatConfig.SeatsFolderName)
		local Driver = Seats and Seats:FindFirstChild(BoatConfig.DriverSeatName)
		local Occupant = Driver and Driver:FindFirstChild("Occupant")
		if not (Occupant and Occupant.Value == Player.Character) then
			return
		end

		for _, Other in ipairs(Players:GetPlayers()) do
			if Other ~= Player then
				Remotes.SyncBoat:FireClient(Other, X, Y, Player)
			end
		end
	end)

	Players.PlayerRemoving:Connect(function(Player)
		pcall(DestroyBoatFor, Player)
	end)

	task.spawn(RunBeachSweep)
end

return BoatService
