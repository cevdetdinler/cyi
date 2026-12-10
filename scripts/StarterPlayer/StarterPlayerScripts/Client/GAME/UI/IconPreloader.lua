-- IconPreloader.luau
--
-- Preloads UI images and the world assets a player meets in their first few seconds, before they can
-- look at either.
--
-- WHY THIS EXISTS: an asset that has never been shown is not downloaded. The first time a button swaps
-- to its pressed variant, or the first time a tree drops its wood, that content is fetched right then -
-- so it flashes blank or invisible for a frame or two. Nothing preloaded any of it before this.
--
-- The authored UI icons come free: ContentProvider walks the GUI tree and finds every Image property
-- already set. The PRESSED variants do not, because they exist only as strings inside controllers
-- until the moment they are assigned - so they are listed here by hand.
--
-- NOT covered here: the resource nodes' own destroyed-state models. ResourceNodeController already
-- preloads those 33 templates itself at Start. This handles what those nodes DROP, which nothing did.
--
-- API:
--   IconPreloader.Start()

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local IconPreloader = {}

local IsStarted = false

-- The swapped-to variants. Every one of these is assigned at runtime and appears nowhere in the tree,
-- so nothing else would ever find them.
local HiddenVariants = {
	"rbxassetid://88483633941575", -- Inventory, open
	"rbxassetid://82039335825900", -- Achievements, open
	"rbxassetid://92468803403901", -- Shop, open
	"rbxassetid://99185269754589", -- Rewards, open
	"rbxassetid://80205781476008", -- Settings, open
	"rbxassetid://122976060211691", -- Island Access, open
}

-- World folders whose contents appear the first time a player chops, mines or picks something up.
--
-- Listed rather than sweeping all of Assets.GAME: that tree includes Plot, which is 131 tile models
-- and by far the heaviest thing in the game. Preloading it would stall the very startup this is
-- supposed to smooth out.
local WorldFolders = {
	"ResourceNodeAssets", -- the wood, stone and mushroom that drop out of a node
	"ItemSpawns", -- lucky blocks, bombs, rockets and the rest
	"Fruit",
	"Crops",
	"Particles", -- the chop VFX, wanted on the FIRST swing rather than the second
	"FX_Assets",
}

local function Collect()
	local Assets = {}
	local Seen = {}

	local function Add(Id)
		if type(Id) == "string" and Id ~= "" and not Seen[Id] then
			Seen[Id] = true
			table.insert(Assets, Id)
		end
	end

	-- Everything authored into the interface, wherever it lives.
	local PlayerGui = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
	for _, Root in ipairs({ PlayerGui, ReplicatedStorage:FindFirstChild("Assets") }) do
		if Root then
			for _, Descendant in ipairs(Root:GetDescendants()) do
				if Descendant:IsA("ImageLabel") or Descendant:IsA("ImageButton") then
					Add(Descendant.Image)
				elseif Descendant:IsA("Decal") or Descendant:IsA("Texture") then
					Add(Descendant.Texture)
				end
			end
		end
	end

	return Assets
end

-- The world models. Passed as INSTANCES, not id strings: a mesh has a MeshId and a TextureId and
-- possibly a surface appearance, and handing ContentProvider the instance makes it resolve all of
-- them. Collecting the ids by hand would miss whichever one nobody thought of.
local function CollectWorld()
	local Instances = {}

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	if not GameAssets then
		return Instances
	end

	for _, Name in ipairs(WorldFolders) do
		local Folder = GameAssets:FindFirstChild(Name)
		if Folder then
			for _, Descendant in ipairs(Folder:GetDescendants()) do
				if Descendant:IsA("MeshPart") or Descendant:IsA("SpecialMesh")
					or Descendant:IsA("Decal") or Descendant:IsA("Texture")
					or Descendant:IsA("ParticleEmitter") then
					table.insert(Instances, Descendant)
				end
			end
		end
	end

	return Instances
end

function IconPreloader.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	-- Off the main thread and never blocking: a slow or missing asset must not hold up the rest of the
	-- client's startup, and PreloadAsync yields until every item resolves.
	task.spawn(function()
		-- THE FOUR PRESSED VARIANTS FIRST, IMMEDIATELY, IN THEIR OWN BATCH.
		--
		-- They used to be queued at the front of the main batch, which sounds equivalent and is not:
		-- PreloadAsync yields on every item, and the main batch is 176 images behind a two second wait.
		-- A player who joins and presses a bar button within three seconds beats the whole thing, which
		-- is exactly the case this module exists to fix.
		--
		-- The wait is there so the TREE SWEEP finds a populated PlayerGui. A hardcoded list of four ids
		-- needs nothing to have replicated, so it does not wait.
		local Ok, Error = pcall(function()
			ContentProvider:PreloadAsync(HiddenVariants)
		end)

		if not Ok then
			warn("[IconPreloader] variants: " .. tostring(Error))
		end

		-- Late enough that the interface has replicated in, or the sweep finds an empty tree.
		task.wait(2)

		-- UI next. It is smaller than the world batch and the one a player can reach within a second of
		-- spawning, whereas nothing can be chopped until they have walked to it.
		local Assets = Collect()
		if #Assets > 0 then
			-- pcall'd: PreloadAsync throws on a malformed id, and one bad entry must not stop the rest
			-- of the batch from loading.
			Ok, Error = pcall(function()
				ContentProvider:PreloadAsync(Assets)
			end)

			if not Ok then
				warn("[IconPreloader] ui: " .. tostring(Error))
			end
		end

		local World = CollectWorld()
		if #World > 0 then
			Ok, Error = pcall(function()
				ContentProvider:PreloadAsync(World)
			end)

			if not Ok then
				warn("[IconPreloader] world: " .. tostring(Error))
			end
		end
	end)
end

return IconPreloader
