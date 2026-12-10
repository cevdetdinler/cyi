-- PlaceableSpinController.luau
-- Turns the moving part of any placed placeable.
--
-- Client-side deliberately: a server-side spin would replicate a CFrame sixty times a second to every
-- player for the whole duration, to move one mesh. Nothing about the spin is gameplay - it is
-- decoration, so it belongs where it is free.
--
-- Watches for models appearing rather than being told about them, so it covers drills placed by
-- ANYONE on the server, not just this player's.
--
-- API:
--   PlaceableSpinController.Start()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlaceableConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlaceableConfig"))

local PlaceableSpinController = {}

local IsStarted = false

-- Part -> degrees per second.
local Spinning = {}

-- Which config entry a model belongs to, by its name.
local function GetEntry(Model)
	for _, Entry in pairs(PlaceableConfig.Items) do
		if Entry.ModelName == Model.Name and Entry.SpinPartName then
			return Entry
		end
	end
	return nil
end

local function Track(Instance2)
	if not Instance2:IsA("Model") then
		return
	end

	local Entry = GetEntry(Instance2)
	if not Entry then
		return
	end

	local Part = Instance2:FindFirstChild(Entry.SpinPartName)
	if Part and Part:IsA("BasePart") then
		-- The resting height is stored, so the bob is measured from where the part was PLACED rather
		-- than drifting downward a little further every frame.
		Spinning[Part] = {
			Speed = Entry.SpinDegreesPerSecond or 360,
			BobStuds = Entry.SpinBobStuds or 0,
			BobRate = Entry.SpinBobCyclesPerSecond or 0,
			BaseY = Part.Position.Y,
			Phase = 0,
		}
	end
end

function PlaceableSpinController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	for _, Descendant in ipairs(workspace:GetDescendants()) do
		Track(Descendant)
	end

	workspace.DescendantAdded:Connect(Track)

	-- Cleared when the part goes, or the table would grow for every drill ever placed.
	workspace.DescendantRemoving:Connect(function(Descendant)
		if Spinning[Descendant] then
			Spinning[Descendant] = nil
		end
	end)

	RunService.RenderStepped:Connect(function(DeltaTime)
		for Part, State in pairs(Spinning) do
			if Part.Parent then
				State.Phase += DeltaTime

				-- The height is SET from the resting position each frame rather than added to, so
				-- rounding cannot accumulate and walk the part into the ground over twenty seconds.
				local Offset = 0
				if State.BobStuds > 0 then
					Offset = -math.abs(math.sin(State.Phase * State.BobRate * math.pi * 2)) * State.BobStuds
				end

				local Position = Vector3.new(Part.Position.X, State.BaseY + Offset, Part.Position.Z)

				-- Rotated about its OWN axis, so it does not fight the placement or reset when the
				-- model is pivoted.
				Part.CFrame = CFrame.new(Position) * (Part.CFrame - Part.CFrame.Position)
					* CFrame.Angles(0, math.rad(State.Speed * DeltaTime), 0)
			else
				Spinning[Part] = nil
			end
		end
	end)
end

return PlaceableSpinController
