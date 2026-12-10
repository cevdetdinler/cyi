-- MerchantTeleportController.luau
-- The button on the right bar that puts the player in front of their merchant.
--
-- MOVES THE CHARACTER DIRECTLY, with no remote. Roblox gives the client network ownership of its own
-- character, so a server round trip would buy nothing here - the client can already move itself, and a
-- "teleport me" remote would be a remote that teleports anyone anywhere.
--
-- API:
--   MerchantTeleportController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MerchantConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MerchantConfig"))
local UiSfx = require(Shared:WaitForChild("UiSfx"))
local Notify = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("Notify"))

local ClientRoot = script.Parent.Parent.Parent
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))

local MerchantTeleportController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

-- THE BUTTON WE ARE CURRENTLY BOUND TO, held as the instance rather than as a boolean.
--
-- It was `Buttonized = false`, flipped true on the first successful bind, and that is precisely what
-- broke this button [Marc, v3.9.127: "can you see why the shop tp button doesn't work now, it was
-- working fine earlier"].
--
-- RivetUI has ResetOnSpawn = true. The whole bar is destroyed and copied fresh on every respawn, so the
-- button this connected to on join becomes a corpse that still hovers and does nothing - while the latch
-- said the job was done, so WireButton refused to run again AND the retry loop had already exited. Dead
-- for the rest of the session, and only a rejoin brought it back.
--
-- The instance answers both questions a boolean could not: is this a DIFFERENT button, and have I
-- already bound THIS one. Every other controller that reaches into GameBars already rebinds this way;
-- this was the only one that did not.
local WiredButton = nil

-- How far in front of the stall to land, measured from the edge of its hitbox rather than its centre
-- so the distance is the same whatever size the station is.
local StandOffStuds = 5

-- RESOLVED LAZILY, the way StarterPackService resolves TutorialService and for the same two reasons:
-- both modules are required at load by GameBootstrap, so a top-level require is a cycle waiting to
-- happen; and a missing boat system must read as "not in a boat" rather than break the button.
local CachedBoatController = nil

local function GetBoatController()
	if CachedBoatController == nil then
		local Boats = script.Parent.Parent:FindFirstChild("Boats")
		local Module = Boats and Boats:FindFirstChild("BoatController")
		CachedBoatController = Module and require(Module) or false
	end

	return CachedBoatController or nil
end

local function IsInBoat()
	local Controller = GetBoatController()
	if not Controller or type(Controller.GetSeatedBoat) ~= "function" then
		return false
	end

	local Ok, Boat = pcall(Controller.GetSeatedBoat)
	return Ok and Boat ~= nil
end

-- How far up to start the ground check, and how far down to look.
local ProbeHeight = 30
local ProbeDepth = 120

-- TWO RETURNS, because "no station" has two very different causes and they must not be told apart by
-- the caller guessing. nil, false means the plot itself is not there yet - a join that has not finished
-- streaming. nil, true means the plot IS there and simply has no merchant on it, which is the real
-- "you have not unlocked it" case. Telling a still-loading player to go unlock something they may well
-- already own would be worse than the silence this replaces.
local function GetStation()
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	if not Plot then
		return nil, false
	end

	-- THE SAME TEST MerchantController USES: several stations on the plot are called "Visual", and the
	-- merchant's is the one carrying a HITBOX. Matching on the name alone would find the axe upgrade
	-- stand about as often as the merchant.
	for _, Descendant in ipairs(Plot:GetDescendants()) do
		if Descendant.Name == MerchantConfig.StationPartName then
			local Hitbox = Descendant:FindFirstChild(MerchantConfig.StationHitboxName)
			if Hitbox and Hitbox:IsA("BasePart") then
				return Hitbox, true
			end
		end
	end

	return nil, true
end

-- Where the ground is under a point, or nil if there is none.
local function GroundAt(Position, Ignore)
	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Exclude
	Params.FilterDescendantsInstances = Ignore
	Params.IgnoreWater = true

	local Result = workspace:Raycast(
		Position + Vector3.new(0, ProbeHeight, 0),
		Vector3.new(0, -ProbeDepth, 0),
		Params
	)

	return Result and Result.Position or nil
end

-- Is there room for a character to stand here?
local function IsClear(Position, Ignore)
	-- A box roughly a character's size, floated so it does not collide with the floor it is standing on.
	local Params = OverlapParams.new()
	Params.FilterType = Enum.RaycastFilterType.Exclude
	Params.FilterDescendantsInstances = Ignore

	local Parts = workspace:GetPartBoundsInBox(
		CFrame.new(Position + Vector3.new(0, 3.5, 0)),
		Vector3.new(4, 6, 4),
		Params
	)

	for _, Part in ipairs(Parts) do
		if Part.CanCollide then
			return false
		end
	end

	return true
end

-- WHERE TO LAND.
--
-- Tries straight in front of the stall first, then works around it. "In front" is the hitbox's own
-- LookVector, so a station rotated in Studio still puts the player at its face rather than its back.
local function FindSpot(Hitbox, Character)
	local Ignore = { Character }

	-- Out to the edge of the hitbox, then the standoff. Using the hitbox's own depth means a bigger
	-- stall pushes the player further out instead of landing them inside it.
	local Reach = (Hitbox.Size.Z / 2) + StandOffStuds
	local Centre = Hitbox.Position

	-- Straight ahead first, then eight directions around the stall, then further out. The first clear
	-- one with ground under it wins.
	for _, Distance in ipairs({ Reach, Reach + 3, Reach + 6 }) do
		for _, Degrees in ipairs({ 0, 30, -30, 60, -60, 90, -90, 135, -135, 180 }) do
			local Direction = (CFrame.Angles(0, math.rad(Degrees), 0) * Hitbox.CFrame.LookVector)
			local Flat = Vector3.new(Direction.X, 0, Direction.Z)

			if Flat.Magnitude > 0.01 then
				local Candidate = Centre + Flat.Unit * Distance
				local Ground = GroundAt(Candidate, Ignore)

				if Ground and IsClear(Ground, Ignore) then
					return Ground
				end
			end
		end
	end

	return nil
end

local function Teleport()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	-- NOT WHILE WELDED TO A HULL [Marc, v3.9.134: "when you're in a boat and try to teleport to the
	-- merchant, it teleports your whole boat"].
	--
	-- A boat seat is a plain part joined to the character by a Motor6D rather than a Seat, so while
	-- somebody is aboard the character and the hull are ONE assembly. Writing Root.CFrame below drags
	-- the boat along with it, and the player lands at the merchant still sitting in a hull now parked on
	-- the sand.
	--
	-- ASKED FIRST, before the merchant is even looked for. It is about the player's own state rather
	-- than the world's, and it is the thing they can act on immediately - being told to unlock a
	-- merchant they cannot reach yet would be the less useful half of the truth.
	if IsInBoat() then
		Notify.Error("Exit The Boat First")
		return
	end

	local Hitbox, PlotLoaded = GetStation()
	if not Hitbox then
		-- SAY SO RATHER THAN DOING NOTHING. This used to return quietly on the grounds that pressing it
		-- without a merchant "is not doing anything wrong" - but a button that answers a click with
		-- absolutely nothing reads as broken, not as refused, and that is how it was reported.
		--
		-- Only when the plot is actually loaded. Mid-join the merchant is missing because nothing has
		-- streamed in yet, and an owner would be told to go buy what they already have.
		if PlotLoaded then
			Notify.Error("Unlock The Merchant First")
		end
		return
	end

	local Spot = FindSpot(Hitbox, Character)
	if not Spot then
		-- The stall exists but nowhere beside it is standable. Rare, and not the player's doing - but
		-- still a click that must not vanish.
		Notify.Error("No Room To Land")
		return
	end

	-- FACING THE STALL, and only on the horizontal. Looking at the hitbox centre directly would tilt
	-- the character down or up at it, because that centre sits above the ground.
	local Eye = Spot + Vector3.new(0, 3, 0)
	local Target = Vector3.new(Hitbox.Position.X, Eye.Y, Hitbox.Position.Z)

	Root.CFrame = CFrame.lookAt(Eye, Target)

	-- The velocity goes too. Arriving with the speed you left at means sliding away from the spot that
	-- was just carefully chosen.
	Root.AssemblyLinearVelocity = Vector3.zero
	Root.AssemblyAngularVelocity = Vector3.zero
end

-- Returns whether the button is bound, so the callers below know when to stop retrying.
local function WireButton()
	local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local Rivet = Gui and Gui:FindFirstChild("RivetUI")
	local Bars = Rivet and Rivet:FindFirstChild("GameBars")
	local Right = Bars and Bars:FindFirstChild("RightBar")
	-- A SIBLING of ClampingFrame, not inside it: that frame's UIListLayout centres its children, so a
	-- second button there drags Rewards out of position.
	local Button = Right and Right:FindFirstChild("MerchantTeleport")
	local Actual = Button and Button:FindFirstChild("ActualButton")

	if not (Actual and Actual:IsA("GuiButton")) then
		return false
	end

	-- Already bound to THIS one, so nothing to do and nothing connected twice. A fresh copy after a
	-- respawn is a DIFFERENT instance, so this never blocks the rebind that matters.
	if Actual == WiredButton then
		return true
	end

	WiredButton = Actual

	local Scale = Button:FindFirstChildOfClass("UIScale")
	pcall(MenuController.Buttonize, Actual, Scale or Button, 1.06, { IconRotation = false })

	-- The old connection is not disconnected because there is nothing to disconnect from: its button was
	-- destroyed with the bar it lived in.
	Actual.Activated:Connect(function()
		pcall(UiSfx.PlayClick)
		Teleport()
	end)

	return true
end

function MerchantTeleportController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

		-- CONNECTED BEFORE THE FIRST BIND, so a respawn that lands while we are still waiting for the bar
		-- to replicate cannot slip past. Both paths call the same function and it is idempotent on the
		-- instance, so the two racing costs nothing.
		--
		-- Deferred and retried, because the ScreenGui is parented BEFORE the bar underneath it replicates -
		-- a single attempt would miss and leave the button dead until the next respawn, which is the bug
		-- this is here to stop.
		PlayerGui.ChildAdded:Connect(function(Child)
			if Child.Name ~= "RivetUI" then
				return
			end

			task.defer(function()
				for _ = 1, 50 do
					if WireButton() then
						return
					end
					task.wait(0.1)
				end

				warn("[MerchantTeleportController] the teleport button never came back after a respawn")
			end)
		end)

		-- Retried rather than wired once: the bar is a LayerCollector child that can be rebuilt, and the
		-- plot the button points at does not exist for the first few seconds of a join anyway.
		while not WireButton() do
			task.wait(1)
		end
	end)
end

return MerchantTeleportController
