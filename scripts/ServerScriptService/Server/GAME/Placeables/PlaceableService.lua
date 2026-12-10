-- PlaceableService.luau
-- Placing items in the world, and running them once placed.
--
-- SERVER AUTHORITATIVE. The client picks a spot and asks; this re-validates everything - that the
-- player owns the item, that the position is on their own unlocked land, and that nothing is in the
-- way. A client that lies gets refused rather than trusted.
--
-- The item is spent only AFTER validation passes, so a refused placement costs nothing.
--
-- API:
--   PlaceableService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local SoundService = game:GetService("SoundService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlaceableConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlaceableConfig"))
local ResourceNodeUtils = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))

local GameFolder = script:FindFirstAncestor("GAME")
local InventoryService = require(GameFolder:WaitForChild("Inventory"):WaitForChild("InventoryService"))
local PlotService = require(GameFolder:WaitForChild("World"):WaitForChild("PlotService"))
local ResourceNodeService = require(GameFolder:WaitForChild("Resources"):WaitForChild("ResourceNodeService"))

-- How far a model's pivot sits above its lowest point.
--
-- Measured from the parts rather than assumed to be half the height: a model whose pivot is not at
-- its centre - anything with a tall spike on top - would float or sink by the difference.
local function GetPivotToBase(Model)
	local PivotY = Model:GetPivot().Position.Y
	local Lowest = math.huge

	for _, Part in ipairs(Model:GetDescendants()) do
		if Part:IsA("BasePart") then
			local Bottom = Part.Position.Y - (Part.Size.Y / 2)
			if Bottom < Lowest then
				Lowest = Bottom
			end
		end
	end

	if Lowest == math.huge then
		return 0
	end

	return PivotY - Lowest
end

local PlaceableService = {}

local DrillPulseRemote = nil
local RocketPulseRemote = nil

local IsStarted = false

-- Which tile a world position falls on, and whether the player owns it.
--
-- Walks the player's own Land folder rather than testing distance to a plot centre: tiles unlock
-- individually, so owning the plot is not the same as owning the ground under your feet.
local function FindTile(Player, Position)
	local Plot = PlotService.GetPlotFolder(Player)
	local Land = Plot and Plot:FindFirstChild("Land")
	if not Land then
		return nil
	end

	for _, Tile in ipairs(Land:GetChildren()) do
		-- A tile is a MODEL with a Land part inside, not a part named Visual.
		local Part = Tile:IsA("BasePart") and Tile or Tile.PrimaryPart
			or Tile:FindFirstChild("Land", true)
		if Part and Part:IsA("BasePart") then
			local Local = Part.CFrame:PointToObjectSpace(Position)
			if math.abs(Local.X) <= Part.Size.X / 2 and math.abs(Local.Z) <= Part.Size.Z / 2 then
				return Tile
			end
		end
	end

	return nil
end

-- Whether anything important overlaps the footprint.
--
-- A real BOX OVERLAP, not a distance between centres. The old test compared the drill's centre to
-- the node's centre, so a wide rock whose middle sat just outside the radius still overlapped the
-- drill visually - which is exactly the clipping that kept happening.
local function IsClear(Position, Model)
	local _, Size = Model:GetBoundingBox()
	local Footprint = Vector3.new(
		Size.X * (PlaceableConfig.ClearanceFraction or 0.6),
		math.max(Size.Y, 6),
		Size.Z * (PlaceableConfig.ClearanceFraction or 0.6)
	)

	local Params = OverlapParams.new()
	Params.FilterType = Enum.RaycastFilterType.Exclude
	Params.FilterDescendantsInstances = { Model }

	local Parts = workspace:GetPartBoundsInBox(CFrame.new(Position), Footprint, Params)

	-- Only TAGGED things block. Anything else - the ground, decorative detail - is ignored, so a
	-- developed plot does not become unplaceable.
	for _, Part in ipairs(Parts) do
		-- Asked of ResourceNodeUtils rather than matched against a tag name.
		--
		-- Nodes are tagged PER TYPE - ResourceNode_Tree, ResourceNode_Rock - so the single
		-- "ResourceNode" tag I was checking has never existed on anything. Nothing ever blocked.
		local Current = Part
		while Current and Current ~= workspace do
			if ResourceNodeUtils.GetNodeNameFromInstance(Current) then
				return false
			end
			Current = Current.Parent
		end
	end

	return true
end

-- Everything a placement must satisfy, in one place so the client and server cannot disagree.
function PlaceableService.Validate(Player, ItemKey, Position)
	local Entry = PlaceableConfig.Items[ItemKey]
	if not Entry then
		return false, "Unknown item"
	end

	local Tile = FindTile(Player, Position)
	if not Tile then
		return false, "Not your land"
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local Game = Assets and Assets:FindFirstChild("GAME")
	local ModelFolder = Game and Game:FindFirstChild(Entry.ModelFolder)
	local Template = ModelFolder and ModelFolder:FindFirstChild(Entry.ModelName)
	if not Template then
		return false, "No model"
	end

	if not IsClear(Position, Template) then
		return false, "Blocked"
	end

	return true, Template, Entry
end


-- Places one, and runs it.
function PlaceableService.Place(Player, ItemKey, Position)
	local Ok, Template, Entry = PlaceableService.Validate(Player, ItemKey, Position)
	if not Ok then
		return false, Template
	end

	-- Spent only AFTER validation, so a refused placement costs nothing.
	if not InventoryService.SpendItem(Player, Entry.ItemName, 1, { Source = "Placeable" }) then
		return false, "You do not have one"
	end

	local Model = Template:Clone()

	-- Raised by the distance from its PIVOT to its lowest point, not by half its height.
	--
	-- The drill head sticks out the top, so the model is taller above its pivot than below it. Half
	-- the bounding box overshot and left it floating.
	Model:PivotTo(CFrame.new(Position + Vector3.new(0, GetPivotToBase(Model) + (PlaceableConfig.PlacementYOffset or 0), 0)))

	for _, D in ipairs(Model:GetDescendants()) do
		if D:IsA("BasePart") then
			D.Anchored = true
			D.CanCollide = false
		elseif D:IsA("ParticleEmitter") then
			-- On now: they rest disabled in Assets so a stored drill is not quietly spraying.
			D.Enabled = true
		end
	end

	-- The running sound, parented to the model so it stops and cleans up when the drill goes.
	--
	-- Played on the SERVER rather than each client: it is a positional sound on a world object, so
	-- everyone nearby should hear the same thing from the same place.
	if Entry.RunSoundName then
		local Sfx = SoundService:FindFirstChild("SFX")
		local Template = Sfx and Sfx:FindFirstChild(Entry.RunSoundName, true)
		local Anchor = Model.PrimaryPart or Model:FindFirstChildWhichIsA("BasePart")

		if Template and Template:IsA("Sound") and Anchor then
			local Sound = Template:Clone()
			Sound.Looped = true
			Sound.Volume = Entry.RunSoundVolume or Template.Volume
			Sound.RollOffMinDistance = Entry.RunSoundMinDistance or 8
			Sound.RollOffMaxDistance = Entry.RunSoundMaxDistance or 45
			Sound.RollOffMode = Enum.RollOffMode.InverseTapered
			Sound.Parent = Anchor
			Sound:Play()
		end
	end

	local Plot = PlotService.GetPlotFolder(Player)
	Model.Parent = Plot or workspace

	-- The countdown, so you can see how long is left without guessing.
	if Entry.ShowTimer then
		PlaceableService.AttachTimer(Model, Entry.DurationSeconds)
	end

	PlaceableService.Run(Player, Model, Entry)
	return true
end

-- A countdown above the model.
function PlaceableService.AttachTimer(Model, Seconds)
	local Anchor = Model.PrimaryPart or Model:FindFirstChildWhichIsA("BasePart")
	if not Anchor then
		return
	end

	-- Cloned from an authored template rather than built in code, so its look is editable in Studio
	-- rather than living in a script.
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local Game = Assets and Assets:FindFirstChild("GAME")
	local PowerUps = Game and Game:FindFirstChild("PowerUps")
	local Folder = PowerUps and PowerUps:FindFirstChild("PlaceableTimerTemplate")
	local Template = Folder and Folder:FindFirstChildWhichIsA("BillboardGui")
	if not Template then
		return
	end

	local Billboard = Template:Clone()
	Billboard.Adornee = Anchor
	Billboard.Parent = Anchor

	local Label = Billboard:FindFirstChildWhichIsA("TextLabel")
	if not Label then
		return
	end

	task.spawn(function()
		local Ends = os.clock() + Seconds
		while Label.Parent and os.clock() < Ends do
			Label.Text = tostring(math.max(0, math.ceil(Ends - os.clock())))
			task.wait(0.2)
		end
	end)
end

-- Pulses until its time runs out, then removes itself.

function PlaceableService.Run(Player, Model, Entry)
	task.spawn(function()
		local Origin = Model:GetPivot().Position
		local Ends = os.clock() + Entry.DurationSeconds

		-- The model's own sound, if it has one. Looped and parented to the model, so it dies with it.
		for _, D in ipairs(Model:GetDescendants()) do
			if D:IsA("Sound") then
				D.Looped = true
				D:Play()
			end
		end

		-- The model's own timer billboard, if it has one.
		local TimerLabel = nil
		for _, D in ipairs(Model:GetDescendants()) do
			if D:IsA("BillboardGui") then
				D.Adornee = Model.PrimaryPart or Model:FindFirstChildWhichIsA("BasePart")
				local L = D:FindFirstChildWhichIsA("TextLabel", true)
				if L then TimerLabel = L end
			end
		end

		if TimerLabel then
			task.spawn(function()
				while TimerLabel.Parent and os.clock() < Ends do
					TimerLabel.Text = tostring(math.max(0, math.ceil(Ends - os.clock())))
					task.wait(0.2)
				end
			end)
		end

		while os.clock() < Ends and Model.Parent do
			task.wait(Entry.PulseIntervalSeconds or 1)
			if not Model.Parent then
				break
			end

			-- Fire VFX to every client (if the entry uses ground cracks).
			if Entry.EffectName and DrillPulseRemote then
				DrillPulseRemote:FireAllClients(Origin)
			end

			-- Rocket-firing placeables send their shots one at a time, below, once a target is chosen -
			-- a rocket needs somewhere to fly TO, which the ground-crack pulse above does not carry.
			local RocketPower = Entry.RocketPower

			local NodesPerPulse = Entry.NodesPerPulse or 1
			local Hit = 0

			for _, Descendant in ipairs(workspace:GetDescendants()) do
				if Hit >= NodesPerPulse then
					break
				end

				if Descendant:IsA("Model") then
					local NodeName = ResourceNodeUtils.GetNodeNameFromInstance(Descendant)
					if NodeName then
						local NodeEntry = ResourceNodeUtils.GetEntry(NodeName)
						if NodeEntry then
							local Part = Descendant.PrimaryPart or Descendant:FindFirstChildWhichIsA("BasePart")
							if Part and (Part.Position - Origin).Magnitude <= Entry.ReachStuds then
								if Entry.GildsInsteadOfChopping then
									-- Only whole trees that are not already gold.
									local State = tonumber(Descendant:GetAttribute("ResourceState")) or 0
									if NodeEntry.Category == "Wood"
										and State <= 0
										and not Descendant:GetAttribute("IsGold")
										and ResourceNodeUtils.IsLiveNodeInstance(Descendant) then
										Descendant:SetAttribute("IsGold", true)
										Hit += 1
									end
								else
									-- One hit, filtered by interaction.
									--
									-- An entry may name SEVERAL interactions rather than one. The drill
									-- mines and the sprinkler chops, but a rocket does not care what the
									-- thing in front of it is made of - and a placeable that only hits rock
									-- looks completely dead anywhere on the island that has trees.
									local Matches = false
									if Entry.Interactions then
										for _, Wanted in ipairs(Entry.Interactions) do
											if NodeEntry.Interaction == Wanted then
												Matches = true
												break
											end
										end
									else
										Matches = NodeEntry.Interaction == Entry.Interaction
									end

									if Matches then
										-- SKIP ANYTHING ALREADY FINISHED.
										--
										-- A node at its final state is a stump: it cannot be chopped
										-- further, so hitting it burns the pulse and, on the barrel, sends
										-- a rocket at wreckage. The Rockets power learned this the same way
										-- and filters on exactly this pair.
										--
										-- IsLiveNodeInstance on its own is not enough: it only rules out
										-- visuals and nested props, and a stump passes it.
										local State = tonumber(Descendant:GetAttribute("ResourceState")) or 0
										local Finished = State >= ResourceNodeUtils.GetMaxState()

										if Finished or not ResourceNodeUtils.IsLiveNodeInstance(Descendant) then
											Matches = false
										end
									end

									if Matches then
										-- THE ROCKET IS SENT BEFORE THE NODE IS FELLED.
										--
										-- Chopping first destroys or restates the model, and the client would
										-- then have nothing to aim at. The position is read NOW and sent as a
										-- plain Vector3, so it survives the node going away mid-flight.
										--
										-- The flight is cosmetic either way: the damage is already done by the
										-- time the rocket lands, exactly as the Rockets power works.
										if RocketPower and RocketPulseRemote then
											RocketPulseRemote:FireAllClients(RocketPower, Origin,
												Part.Position, tonumber(Entry.RocketLaunchHeightStuds) or 3)
										end

										ResourceNodeService.ChopNode(Player, Descendant, Origin, { SkipDistanceCheck = true, DebounceKey = "Drill" })
										Hit += 1
									end
								end
							end
						end
					end
				end
			end
		end

		if Model.Parent then
			Model:Destroy()
		end
	end)
end



function PlaceableService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if PlaceableConfig.Enabled == false then
		return
	end

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Placeables = Communication:WaitForChild("GAME"):WaitForChild("Placeables")

	DrillPulseRemote = Placeables:WaitForChild("DrillPulse")
	RocketPulseRemote = Placeables:WaitForChild("RocketPulse", 10)

	Placeables:WaitForChild("Place").OnServerInvoke = function(Player, ItemKey, Position)
		if typeof(Position) ~= "Vector3" then
			return false, "Bad position"
		end
		return PlaceableService.Place(Player, ItemKey, Position)
	end
end

return PlaceableService