-- OceanController.luau
-- The ocean surface: a static grid of plane tiles, with textures drifting in opposite circles.
--
-- WHY A GRID AND NOT A FOLLOWING PLANE  (v3.9.59)
--   The follow was not the problem - the SIZE was. A 1600 plane allowed to drift 400 studs off-centre
--   can end 400 studs from the player, and Lighting.FogStart is 1000, so that seam was fully lit. The
--   seabed (4096 x 4096) is twice the sea's width, so bare floor was always showing past it. Rather
--   than fog the seam - which would have erased the other islands, only 790-1200 studs across the
--   lagoon - the tiles simply reach further than anyone can see. See OceanConfig for the full record.
--
-- WHY THE TILES ARE PER-CLIENT
--   Unchanged from the follow version: they are clones, so the place file keeps ONE authored part and
--   Studio stays uncluttered. The authored part is the template and is hidden once the tiles exist.
--
-- WHY THE DRIFT COSTS THE SAME AT ANY TILE COUNT
--   Every tile carries an identical copy of the same two textures, so Layers holds one entry PER
--   CONFIGURED LAYER rather than per texture. The circle is solved twice a frame and then written out,
--   instead of being re-solved for all fifty textures.
--
-- API:
--   OceanController.Start()

-- Players is gone with the follow: nothing here needs to know where the character is any more.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local OceanConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("OceanConfig"))

local OceanController = {}

local IsStarted = false

-- One entry per configured layer, each holding every texture that shares its drift. See the header.
local Layers = {}
local LayerByKey = {}

-- Registers one part's textures against the layer they belong to, creating the layer on first sight.
-- Scale exists only for the under-plane, whose drift is a fraction of the surface's.
local function AddLayers(Part, Scale)
	if not Part then
		return
	end

	for _, Entry in ipairs(OceanConfig.Layers or {}) do
		local Texture = Part:FindFirstChild(Entry.TextureName)
		if Texture and Texture:IsA("Texture") then
			local Key = tostring(Entry.TextureName) .. "|" .. tostring(Scale)
			local Layer = LayerByKey[Key]
			if not Layer then
				Layer = {
					Textures = {},
					-- The authored offset is the CENTRE of the circle, so the pattern is never yanked
					-- away from where it was placed. Every tile is a clone of the same template, so
					-- one reading of it is correct for all of them.
					BaseU = Texture.OffsetStudsU,
					BaseV = Texture.OffsetStudsV,
					Radius = (tonumber(Entry.RadiusStuds) or 5) * Scale,
					Seconds = math.max(0.1, tonumber(Entry.SecondsPerLoop) or 30),
					Direction = (tonumber(Entry.Direction) or 1) >= 0 and 1 or -1,
				}
				LayerByKey[Key] = Layer
				Layers[#Layers + 1] = Layer
			end
			Layer.Textures[#Layer.Textures + 1] = Texture
		end
	end
end

function OceanController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if OceanConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local Template = workspace:WaitForChild(OceanConfig.PartName or "OceanTop", 30)
		if not Template then
			return
		end

		local Tiling = OceanConfig.Tiling or {}
		local Size = math.max(1, tonumber(Tiling.TileStuds) or 2000)
		local Count = math.max(1, math.floor(tonumber(Tiling.Count) or 5))

		local BaseY = Template.Position.Y
		-- Defaults to the authored part's own position, so a place without a configured centre still
		-- gets water where the part was put.
		local CentreX = tonumber(Tiling.CentreX) or Template.Position.X
		local CentreZ = tonumber(Tiling.CentreZ) or Template.Position.Z

		-- Nothing underneath is worth looking at through an opaque lid. See OceanConfig.
		local Clear = tonumber(OceanConfig.SurfaceTransparency) or Template.Transparency

		local UnderCfg = OceanConfig.UnderLayer or {}
		local UnderOn = UnderCfg.Enabled ~= false
		local UnderY = BaseY - (tonumber(UnderCfg.DepthStuds) or 0)
		local UnderClear = tonumber(UnderCfg.TextureTransparency)

		-- One folder, so twenty-five parts never clutter the workspace root and anything that needs to
		-- find every piece of water has one place to look.
		local Grid = Instance.new("Folder")
		Grid.Name = Tiling.FolderName or "_OceanGrid"
		Grid.Parent = workspace

		-- Cloned BEFORE the template is hidden, or every tile would inherit the hiding.
		local Half = (Count - 1) / 2
		for I = 0, Count - 1 do
			for J = 0, Count - 1 do
				local X = CentreX + (I - Half) * Size
				local Z = CentreZ + (J - Half) * Size

				local Tile = Template:Clone()
				Tile.Name = "_OceanTile"
				Tile.Anchored = true
				Tile.CanCollide = Template.CanCollide
				Tile.Size = Vector3.new(Size, Template.Size.Y, Size)
				Tile.Position = Vector3.new(X, BaseY, Z)
				Tile.Transparency = Clear
				Tile.Parent = Grid
				AddLayers(Tile, 1)

				-- THE UNDER-PLANE, one per tile. Cloned from the same template so it inherits the same
				-- textures and tiling; only its height, its own invisibility and its drift rate differ.
				if UnderOn then
					local Under = Template:Clone()
					Under.Name = "_OceanTileUnder"
					Under.Anchored = true
					Under.CanCollide = false
					-- Never queried. The swimmer's floor probe and anything else casting down through
					-- the water must pass straight through it, and it is not a surface anyone can
					-- stand on.
					Under.CanQuery = false
					Under.CanTouch = false
					-- The PART is invisible; only its textures are ever seen.
					Under.Transparency = 1
					Under.Size = Vector3.new(Size, Template.Size.Y, Size)
					Under.Position = Vector3.new(X, UnderY, Z)
					for _, D in ipairs(Under:GetDescendants()) do
						if D:IsA("Texture") or D:IsA("Decal") then
							D.Transparency = UnderClear or D.Transparency
						end
					end
					Under.Parent = Grid
					AddLayers(Under, tonumber(UnderCfg.DriftScale) or 0.5)
				end
			end
		end

		-- The authored part stays in the workspace under its own name - BoatConfig.GetSeaLevelY finds it
		-- there - but is never seen again, so its size, textures and Y stay editable in Studio.
		Template.Transparency = 1
		for _, D in ipairs(Template:GetDescendants()) do
			if D:IsA("Texture") or D:IsA("Decal") then
				D.Transparency = 1
			end
		end
		Template.CanCollide = false

		-- The whole per-frame cost of the ocean. No tile is ever moved again.
		RunService.RenderStepped:Connect(function()
			-- Driven off the clock rather than accumulated deltas, so the two layers cannot drift out
			-- of phase with each other over a long session.
			local Now = os.clock()

			for _, Layer in ipairs(Layers) do
				local Angle = ((Now / Layer.Seconds) * math.pi * 2) * Layer.Direction
				local U = Layer.BaseU + math.cos(Angle) * Layer.Radius
				local V = Layer.BaseV + math.sin(Angle) * Layer.Radius
				for _, Texture in ipairs(Layer.Textures) do
					Texture.OffsetStudsU = U
					Texture.OffsetStudsV = V
				end
			end
		end)
	end)
end

return OceanController
