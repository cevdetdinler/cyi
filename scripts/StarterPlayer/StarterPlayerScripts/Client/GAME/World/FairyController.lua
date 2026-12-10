-- FairyController.luau
-- The fairies you see: glowing orbs that hover round the hut and fly to the garden when the server
-- says something was planted or harvested.
--
-- ENTIRELY COSMETIC and entirely local, the same as the bees. The server decides what actually happens
-- and fires Action; this just flies an orb there and back. If a flight is mid-air when the crop is
-- planted, nobody can tell.
--
-- API:
--   FairyController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FairyConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("FairyConfig"))
local CropConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("CropConfig"))

local FairyController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local Fairies = {}
local HutPosition = nil
local LocalFolder = nil

local function GetPlotFolder()
	local World = workspace:FindFirstChild("GAME")
	local Plots = World and World:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	return Plot and Plot:FindFirstChild("Land")
end

local function FindHut()
	local Land = GetPlotFolder()
	local Tile = Land and Land:FindFirstChild(FairyConfig.PlotCoords)
	local Hut = Tile and Tile:FindFirstChild(FairyConfig.HutModelName)
	return Hut
end

-- THE HUT'S BASE, NOT ITS PIVOT.
--
-- HoverHeight reads as "this far above the ground the hut stands on", and every other number here is
-- written against that. GetPivot was the wrong anchor: the hut has NO PrimaryPart, so the pivot falls
-- back to the bounding box CENTRE - 5.92 studs up an 11.85 stud model. Adding HoverHeight to that put
-- the ring at 20.35, which is 11.9 studs above the ground and 0.9 studs UNDER the roof apex, while
-- HoverRadius 6 against a 7.7 x 8.3 footprint held it ~2 studs outside the walls. So the orbs circled
-- in open air off the side of the roof, never touching the hut - they read as floating in mid air
-- rather than living at the hut, which is the whole point of them.
--
-- Measured off the bounding box rather than a named part because the hut is an imported mesh set with
-- no part worth singling out, and a bbox bottom stays correct if the model is ever re-imported.
local function GetHutBase(Hut)
	local Frame, Size = Hut:GetBoundingBox()
	return Vector3.new(Frame.Position.X, Frame.Position.Y - Size.Y * 0.5, Frame.Position.Z)
end

-- The garden slot part for a given index, so a fairy flies to the actual crop rather than the middle
-- of the plot.
local function FindSlotPart(Index)
	local Land = GetPlotFolder()
	local Tile = Land and Land:FindFirstChild(FairyConfig.GardenPlotCoords)
	local Garden = Tile and Tile:FindFirstChild(CropConfig.GardenModelName or "Garden")
	if not Garden then
		return nil
	end
	return Garden:FindFirstChild((CropConfig.SlotPartPrefix or "Crop_") .. Index, true)
end

-- Defined above BuildFairy because a new fairy is placed at its hover point the moment it is made.
local function HoverPoint(Fairy, Clock)
	if not HutPosition then
		return nil
	end
	local Radius = tonumber(FairyConfig.HoverRadius) or 6
	local Angle = Fairy.Orbit + Clock * 0.6
	local Bob = math.sin(Clock * (tonumber(FairyConfig.BobSpeed) or 2.2) + Fairy.Phase)
		* (tonumber(FairyConfig.BobHeight) or 0.6)
	return HutPosition + Vector3.new(
		math.cos(Angle) * Radius,
		(tonumber(FairyConfig.HoverHeight) or 5) + Bob,
		math.sin(Angle) * Radius
	)
end

local function BuildFairy(Index)
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(FairyConfig.RigFolder)
	local Template = Folder and Folder:FindFirstChild(FairyConfig.RigName)
	if not Template then
		return nil
	end

	local Model = Template:Clone()
	Model.Name = "Fairy" .. Index

	-- Belt and braces: the asset is authored collisionless, but a stray colliding orb would shove the
	-- player around and catch on terrain, and it is cheap to guarantee here.
	for _, d in ipairs(Model:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = false
		end
	end

	local Root = Model.PrimaryPart or Model:FindFirstChildWhichIsA("BasePart")
	if not Root then
		Model:Destroy()
		return nil
	end
	Model.PrimaryPart = Root

	if FairyConfig.TrailEnabled then
		-- Two attachments a little apart, because a Trail needs a width to draw between.
		local A0 = Instance.new("Attachment")
		A0.Name = "TrailA"
		A0.Position = Vector3.new(0, (tonumber(FairyConfig.TrailWidth) or 0.55) * 0.5, 0)
		A0.Parent = Root

		local A1 = Instance.new("Attachment")
		A1.Name = "TrailB"
		A1.Position = Vector3.new(0, -(tonumber(FairyConfig.TrailWidth) or 0.55) * 0.5, 0)
		A1.Parent = Root

		local Trail = Instance.new("Trail")
		Trail.Attachment0 = A0
		Trail.Attachment1 = A1
		Trail.Lifetime = tonumber(FairyConfig.TrailLifetime) or 0.55
		Trail.Color = FairyConfig.TrailColour
		Trail.Transparency = FairyConfig.TrailTransparency
		Trail.LightEmission = 1
		Trail.FaceCamera = true
		Trail.Parent = Root
	end

	Model.Parent = LocalFolder

	local Fairy = {
		Model = Model,
		Root = Root,
		-- Each orb gets its own phase and orbit so five of them do not fly as one blob.
		Phase = math.random() * math.pi * 2,
		Orbit = math.random() * math.pi * 2,
		State = "Hover",
		Target = nil,
		WorkUntil = 0,
	}

	-- PLACED AT THE HUT IMMEDIATELY.
	--
	-- A cloned model sits at the origin until something moves it, so the first Heartbeat had them
	-- flying in from across the map - which read as them arriving from nowhere rather than living at
	-- the hut. The trail made it worse by drawing the whole journey.
	if HutPosition then
		local Start = HoverPoint(Fairy, 0)
		if Start then
			Model:PivotTo(CFrame.new(Start))
		end
	end

	return Fairy
end

local function Step(DeltaTime, Clock)
	local Speed = tonumber(FairyConfig.FlySpeed) or 42
	local Arrive = tonumber(FairyConfig.ArriveDistance) or 3

	for _, Fairy in ipairs(Fairies) do
		if Fairy.Model.Parent then
			local Here = Fairy.Root.Position
			local Goal

			if Fairy.State == "Fly" and Fairy.Target then
				Goal = Fairy.Target
				if (Goal - Here).Magnitude <= Arrive then
					Fairy.State = "Work"
					Fairy.WorkUntil = Clock + (tonumber(FairyConfig.WorkSeconds) or 0.8)
				end
			elseif Fairy.State == "Work" then
				Goal = Fairy.Target
				if Clock >= Fairy.WorkUntil then
					Fairy.State = "Hover"
					Fairy.Target = nil
				end
			else
				Goal = HoverPoint(Fairy, Clock)
			end

			if Goal then
				-- Eased rather than snapped, so an orb slows into its target instead of stopping dead.
				local Delta = Goal - Here
				local Distance = Delta.Magnitude
				local Move = math.min(Distance, Speed * DeltaTime)
				local Next = Distance > 0.01 and (Here + Delta.Unit * Move) or Here

				-- Slow yaw: with no wings, rotation is what keeps a bare orb from looking frozen.
				local Spin = Clock * (tonumber(FairyConfig.SpinSpeed) or 1.5) + Fairy.Phase
				Fairy.Model:PivotTo(CFrame.new(Next) * CFrame.Angles(0, Spin, 0))
			end
		end
	end
end

-- Sends the nearest idle fairy to a slot. Falls back to any fairy so an action is never silently
-- ignored just because they are all busy.
local function SendFairy(Index)
	local Part = FindSlotPart(Index)
	if not Part then
		return
	end

	local Target = Part.Position + Vector3.new(0, 3, 0)
	local Best, BestDistance = nil, math.huge
	for _, Fairy in ipairs(Fairies) do
		if Fairy.State == "Hover" then
			local D = (Fairy.Root.Position - Target).Magnitude
			if D < BestDistance then
				Best, BestDistance = Fairy, D
			end
		end
	end
	Best = Best or Fairies[math.random(1, math.max(1, #Fairies))]
	if Best then
		Best.State = "Fly"
		Best.Target = Target
	end
end

function FairyController.Start()
	if IsStarted or FairyConfig.Enabled == false then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Folder = Communication:WaitForChild("GAME"):WaitForChild("Fairy")

		-- DELIBERATELY A PLAIN WORKSPACE FOLDER, not a child of the player's plot.
		--
		-- The plot is server-owned and replicated; client-made instances parented under it are liable to
		-- be culled when the server touches the model or streaming reclaims it, which would delete the
		-- orbs out from under this script. Their POSITION is driven from the hut every Heartbeat, so
		-- sitting outside the plot costs nothing - they follow it either way.
		LocalFolder = workspace:FindFirstChild(FairyConfig.LocalFolderName)
		if not LocalFolder then
			LocalFolder = Instance.new("Folder")
			LocalFolder.Name = FairyConfig.LocalFolderName
			LocalFolder.Parent = workspace
		end

		-- Rebuilt when the hut appears or moves, since the plot streams in after the client starts.
		local function Rescan()
			local Hut = FindHut()
			if not Hut then
				HutPosition = nil
				return
			end
			HutPosition = GetHutBase(Hut)

			if #Fairies == 0 then
				for Index = 1, math.max(1, tonumber(FairyConfig.Count) or 5) do
					local F = BuildFairy(Index)
					if F then
						table.insert(Fairies, F)
					end
				end
			end
		end

		Rescan()
		task.spawn(function()
			-- Fast while the hut is still missing, slow once it is found.
			--
			-- A flat five second poll meant the plot streamed in just after a scan and the fairies did
			-- not appear for another five seconds, which read as them arriving late for no reason.
			while true do
				task.wait(HutPosition and 5 or 0.4)
				pcall(Rescan)
			end
		end)

		Folder:WaitForChild("Action").OnClientEvent:Connect(function(_Kind, Index)
			pcall(SendFairy, Index)
		end)

		local Clock = 0
		RunService.Heartbeat:Connect(function(DeltaTime)
			Clock += DeltaTime
			if HutPosition then
				Step(DeltaTime, Clock)
			end
		end)
	end)
end

return FairyController
