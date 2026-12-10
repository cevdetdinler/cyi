-- RainbowTreeController.luau
-- Paints nodes carrying an IsRainbow attribute and cycles them through the colour wheel.
--
-- THE SAME SHAPE AS GoldTreeController, deliberately: the server stamps an attribute, the client
-- paints, and the original colours, materials, textures and SurfaceAppearances are parked so they can
-- be put back exactly. That controller learned several things the hard way and they apply here too -
-- a SurfaceAppearance overrides Color entirely, textures show through paint as dirt, and originals
-- must be saved ONCE or a repaint makes the painted colour the thing to restore.
--
-- ONE CLOCK FOR THE WHOLE SERVER. Every rainbow node reads its hue from the same running time rather
-- than from when it was stamped, so a dozen of them cycle together instead of drifting apart.
--
-- API:
--   RainbowTreeController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RainbowNodeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("RainbowNodeConfig"))
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))
-- The one place that answers "is this close enough to be worth drawing". Same module, same setting and
-- the same radius WorkerCullController uses for other people's crews - see the note above ShouldCycle.
local DetailCull = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("DetailCull"))

local RainbowTreeController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

-- Model -> { Parts = { [BasePart] = { Color, Material, TextureID } }, Surfaces = { [SurfaceAppearance] = parent } }
local Painted = {}

-- Model -> the ParticleEmitter this controller added, so it can be taken away again.
local Sparkles = {}

-- Model -> true when the node stands on somebody ELSE's island.
--
-- Resolved once and remembered, because a node cannot change islands - and because the answer is wanted
-- every frame, where walking the ancestry each time would cost more than the paint it is trying to
-- avoid.
--
-- WEAK KEYS. A node is destroyed when its plot is torn down, and a strong table here would hold the
-- dead model - see RIVET 1.13.41, where exactly this shape was the memory leak.
local Foreign = setmetatable({}, { __mode = "k" })

-- THE BIGGEST PART, which is where the sparkles go.
--
-- A node is a pile of parts of wildly different sizes - a trunk, a canopy, a few rocks at its foot -
-- and an emitter on whichever happens to be first puts the sparkles somewhere arbitrary. The largest
-- part is the one a player is looking at. The gold controller solved the same problem the same way.
local function BiggestPart(Model)
	local Best, BestVolume = nil, 0
	for _, Descendant in ipairs(Model:GetDescendants()) do
		if Descendant:IsA("BasePart") and Descendant.Name ~= "Holder" then
			local Size = Descendant.Size
			local Volume = Size.X * Size.Y * Size.Z
			if Volume > BestVolume then
				Best, BestVolume = Descendant, Volume
			end
		end
	end
	return Best
end

local function RemoveSparkles(Model)
	local Emitter = Sparkles[Model]
	Sparkles[Model] = nil
	if Emitter and Emitter.Parent then
		Emitter:Destroy()
	end
end

-- THE GOLD TREE'S OWN STAR EMITTER, borrowed and recoloured.
--
-- Cloned from Assets.GAME.GoldTreeReference rather than built here: it is a hand-authored emitter with
-- a proper size curve, a soft spread and a star texture, and a from-scratch one does not look like it.
-- Only the colour is ours.
--
-- FROM ReplicatedStorage, NOT THE WORKSPACE. StreamingEnabled means a workspace model outside the
-- streaming radius reaches the client with no parts at all - the note on GoldTreeController's own
-- lookup, which is how gilded trees once ended up with no effects whatsoever.
local ReferenceEmitter = nil

local function GetReferenceEmitter()
	if ReferenceEmitter and ReferenceEmitter.Parent then
		return ReferenceEmitter
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Reference = GameAssets and GameAssets:FindFirstChild("GoldTreeReference")
	if not Reference then
		return nil
	end

	-- Found by class rather than by name, so renaming the emitter in the reference cannot silently
	-- switch the sparkles off - the same reasoning as the gold controller's effect-part lookup.
	for _, Descendant in ipairs(Reference:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			ReferenceEmitter = Descendant
			return ReferenceEmitter
		end
	end

	return nil
end

local function AddSparkles(Model)
	if RainbowNodeConfig.Sparkles == false then
		return
	end

	-- The node's parts are swapped as it is chopped, so an emitter parented to a part that has since
	-- gone needs replacing rather than keeping.
	local Existing = Sparkles[Model]
	if Existing and Existing.Parent then
		return
	end

	local Host = BiggestPart(Model)
	local Template = GetReferenceEmitter()
	if not Host or not Template then
		return
	end

	local Emitter = Template:Clone()
	Emitter.Name = "RainbowSparkles"
	Emitter.Enabled = true

	-- The rate is the one thing worth overriding: the gold emitter's is tuned for a single gilded tree
	-- and nine rainbow ones at once is a different picture.
	local Rate = tonumber(RainbowNodeConfig.SparkleRate)
	if Rate then
		Emitter.Rate = Rate
	end

	Emitter.Parent = Host
	Sparkles[Model] = Emitter
end

-- The parts currently being tinted each frame, flattened so the render loop is not walking the tree.
local Live = {}

local function Restore(Model)
	RemoveSparkles(Model)

	local Saved = Painted[Model]
	if not Saved then
		return
	end
	Painted[Model] = nil
	Live[Model] = nil

	for Part, Original in pairs(Saved.Parts) do
		if Part.Parent then
			Part.Color = Original.Color
			Part.Material = Original.Material
			if Original.TextureID and Part:IsA("MeshPart") then
				Part.TextureID = Original.TextureID
			end
		end
	end

	-- Put the SurfaceAppearances back where they came from.
	for Surface, Parent in pairs(Saved.Surfaces) do
		if Surface and Parent and Parent.Parent then
			Surface.Parent = Parent
		end
	end
end

local function Paint(Model)
	local Saved = Painted[Model] or { Parts = {}, Surfaces = {} }
	Painted[Model] = Saved

	local Parts = {}

	for _, Descendant in ipairs(Model:GetDescendants()) do
		if Descendant:IsA("BasePart") and Descendant.Name ~= "Holder" then
			-- SAVED ONCE. Painting an already-rainbow part must not record the painted colour as the
			-- thing to go back to - the gold controller's note on exactly this.
			if Saved.Parts[Descendant] == nil then
				Saved.Parts[Descendant] = {
					Color = Descendant.Color,
					Material = Descendant.Material,
					TextureID = Descendant:IsA("MeshPart") and Descendant.TextureID or nil,
				}
			end

			Descendant.Material = RainbowNodeConfig.Material

			-- Bark showing through a neon tint reads as dirt.
			if Descendant:IsA("MeshPart") then
				Descendant.TextureID = ""
			end

			-- A SurfaceAppearance overrides Color completely, so the part would stay bark-coloured
			-- however it is tinted. Parked aside rather than deleted, so Restore can put it back.
			local Surface = Descendant:FindFirstChildOfClass("SurfaceAppearance")
			if Surface then
				Saved.Surfaces[Surface] = Descendant
				Surface.Parent = nil
			end

			table.insert(Parts, Descendant)
		end
	end

	Live[Model] = Parts
	AddSparkles(Model)
end

local function Apply(Model)
	if not Model.Parent then
		Restore(Model)
		return
	end

	if Model:GetAttribute("IsRainbow") then
		Paint(Model)
	else
		Restore(Model)
	end
end

local function Watch(Model)
	Apply(Model)

	Model:GetAttributeChangedSignal("IsRainbow"):Connect(function()
		Apply(Model)
	end)

	-- A node's parts are swapped as it is chopped through its destroyed states, so the paint has to be
	-- reapplied to whatever is there now. Same reason the gold controller watches for geometry changes.
	Model.DescendantAdded:Connect(function()
		if Model:GetAttribute("IsRainbow") then
			task.defer(Apply, Model)
		end
	end)

	Model.AncestryChanged:Connect(function()
		if not Model.Parent then
			Restore(Model)
		end
	end)
end

-- Whose island is this node on? Walks up to the plot folder, which is named for its owner - the same
-- definition of ownership every other system here uses.
local function IsForeign(Model)
	local Cached = Foreign[Model]
	if Cached ~= nil then
		return Cached
	end

	local Result = false
	local Current = Model.Parent
	while Current and Current ~= workspace do
		local Parent = Current.Parent
		if Parent and Parent.Name == "Plots" then
			Result = Current.Name ~= LocalPlayer.Name
			break
		end
		Current = Parent
	end

	Foreign[Model] = Result
	return Result
end

-- SOMEBODY ELSE'S RAINBOW STOPS CYCLING ONCE YOU ARE AWAY FROM IT [Marc, v3.9.145: "make other people's
-- rainbow resources not cycle colors when you are away at certain range you can use the NPC simulation
-- radius for it"].
--
-- YOUR OWN ARE NEVER STOPPED, at any setting. A rainbow node is a limited, timed thing worth running to
-- - an island of yours that stops shimmering because of a graphics option is a bug report, not an
-- optimisation. That is the same rule WorkerCullController states for your own crew.
--
-- THE NPC SIMULATION RADIUS, as Marc asked, and it fits better than a new setting would: it already
-- means "how much of other people's islands do I want animating", which is exactly this question. Six
-- islands of nine nodes each is a lot of neon flashing on the horizon for somebody who is nowhere near.
--
-- IT STOPS ON ITS LAST COLOUR rather than being restored. The node keeps its paint and simply holds a
-- hue, so a distant island still reads as "something rare is over there" - which is the whole point of
-- the node - without a frame of work per node per tick.
--
-- FAILS TOWARD DRAWING: DetailCull.IsNear answers true when culling is off, when the position is bad,
-- and when there is no camera yet.
local function ShouldCycle(Model, Parts)
	if not IsForeign(Model) then
		return true
	end

	local Reference = Parts[1]
	if not (Reference and Reference.Parent) then
		return true
	end

	return DetailCull.IsNear(Reference.Position, DetailCull.NpcRadius())
end

function RainbowTreeController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if RainbowNodeConfig.Enabled == false then
		return
	end

	local Prefix = ResourceNodeCatalog.Settings.TagPrefix or "ResourceNode_"

	-- Every node type carries its own tag, so each is watched rather than scanning the workspace.
	for Name in pairs(ResourceNodeCatalog.Nodes) do
		local Tag = Prefix .. Name

		for _, Model in ipairs(CollectionService:GetTagged(Tag)) do
			if Model:IsA("Model") then
				Watch(Model)
			end
		end

		CollectionService:GetInstanceAddedSignal(Tag):Connect(function(Model)
			if Model:IsA("Model") then
				Watch(Model)
			end
		end)
	end

	-- THE CYCLE. One loop for every rainbow node in the place, reading a shared clock so they move
	-- together. Per-node tweens would drift, and a dozen of them out of phase looks like a fault.
	RunService.Heartbeat:Connect(function()
		local Cycle = math.max(0.1, tonumber(RainbowNodeConfig.CycleSeconds) or 6)
		local Alpha = (os.clock() % Cycle) / Cycle
		local Color = RainbowNodeConfig.ColorAt(Alpha)

		for Model, Parts in pairs(Live) do
			if Model.Parent then
				if not ShouldCycle(Model, Parts) then
					continue
				end

				for _, Part in ipairs(Parts) do
					if Part.Parent then
						Part.Color = Color
					end
				end

				-- The sparkles ride the same colour, a little ahead on the wheel so they read as
				-- sparks coming OFF the tree rather than as more of the tree.
				local Emitter = Sparkles[Model]
				if Emitter and Emitter.Parent then
					Emitter.Color = ColorSequence.new(RainbowNodeConfig.ColorAt(Alpha + 0.08))
				end
			else
				Live[Model] = nil
				RemoveSparkles(Model)
			end
		end
	end)
end

return RainbowTreeController
