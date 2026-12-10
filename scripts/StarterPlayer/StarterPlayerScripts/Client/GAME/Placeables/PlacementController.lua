-- PlacementController.luau
-- Choosing where to put a placeable.
--
-- Shows a ghost of the model in front of you, tinted green where it can go and red where it cannot,
-- with a cancel button. Clicking asks the server, which re-checks everything - the ghost is a
-- preview, not a decision.
--
-- The client's validity test and the server's are deliberately the SAME RULES from the same config,
-- so a green ghost is not refused on click. But the server still decides.
--
-- API:
--   PlacementController.Start()
--   PlacementController.Begin(ItemKey)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlaceableConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlaceableConfig"))
local ResourceNodeUtils = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))
local MenuController = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local InputService = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("Input"):WaitForChild("InputService"))
local KeybindIconManager = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("KeybindIconManager"))

-- What the hint tells you to press, in the words of whatever you are holding.
--
-- "Click to place" is wrong on two of the three platforms, and placement is one of the few flows
-- with no button to look at - the ghost is out in the world, so the hint line is the only
-- instruction there is.
--
-- CONSOLE READS AS A GLYPH PLUS "to place" rather than spelling the trigger out. It used to say
-- "Press RT to place" in words purely because no trigger art existed; now that ButtonR2 has a glyph
-- on both pads, the icon carries it and the platform's own naming - RT against R2 - comes from the
-- art rather than from a string comparison here.
local function PlaceVerb()
	local Platform = InputService.Platform
	if Platform == "Mobile" then
		return "Tap to place"
	end

	if Platform == "Console" then
		return "to place"
	end

	return "Click to place"
end

-- How far a model's pivot sits above its lowest point.
--
-- Measured rather than assumed to be half the height: the drill head sticks out the top, so the model
-- is taller above its pivot than below and half the bounding box left it floating.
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

local PlacementController = {}

-- Where the hint line sits with and without the trigger glyph beside it. Authored centre is 0.5;
-- 0.56 clears the 40px glyph and its gap without pushing "to place" off centre enough to notice.
local HINT_X_CENTRED = 0.5
local HINT_X_WITH_GLYPH = 0.56

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local PlaceRemote = nil
local Prompt = nil

local Ghost = nil
local GhostConnection = nil
local ActiveKey = nil
local IsValid = false

-- Tints the ghost green or red.
--
-- A HIGHLIGHT rather than setting each part's Color: the drill is textured MeshParts, and Color on a
-- textured mesh is barely visible - which is why the ghost never appeared to change at all.
--
-- The highlight is created once and recoloured, not rebuilt each frame.
local GhostHighlight = nil

local function Tint(Model, Colour)
	if not GhostHighlight or GhostHighlight.Parent ~= Model then
		GhostHighlight = Instance.new("Highlight")
		GhostHighlight.Name = "PlacementTint"
		-- A Highlight's fill does NOT render on parts with any transparency at all, so the ghost is
		-- kept OPAQUE and the Highlight supplies the whole look. Every previous attempt raised the
		-- fill strength, which was never the problem.
		GhostHighlight.FillTransparency = 0.35
		GhostHighlight.OutlineTransparency = 0
		-- AlwaysOnTop so the tint reads even where the drill sits behind a tree.
		GhostHighlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		GhostHighlight.Adornee = Model
		GhostHighlight.Parent = Model
	end

	GhostHighlight.FillColor = Colour
	GhostHighlight.OutlineColor = Colour
end

-- Where the ghost sits: in front of the player, on the ground.
local function GetTargetPosition()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return nil
	end

	local Ahead = Root.Position + (Root.CFrame.LookVector * (PlaceableConfig.PlaceDistanceStuds or 10))

	-- Dropped onto the GROUND below.
	--
	-- The character, the ghost and every RESOURCE NODE are ignored: the ray used to accept whatever
	-- it hit first, so standing beside a rock put the ghost neatly on top of it. Excluding nodes means
	-- the ray passes through them to the land underneath, and the clearance test then refuses the spot
	-- properly instead of the drill perching on the obstruction.
	-- An INCLUDE list of the player's own land, rather than excluding things one by one.
	--
	-- Excluding was always going to be incomplete: nodes were filtered out, but processing machines,
	-- fences, the merchant stall and anything else unlisted still caught the ray and let the drill
	-- perch on top. Including only Land means the ghost sits on the ground or nowhere at all.
	-- Only each tile's GROUND PART.
	--
	-- Trees and rocks are DESCENDANTS of the tiles, so including the Land folder included everything
	-- standing on it - which is precisely why the ghost climbed onto treetops.
	--
	-- The plot is found by NAME, which is how the rest of the codebase does it. My Owner-value lookup
	-- found nothing on the client, so no ground was ever detected and the ghost froze wherever it was.
	local Land = {}
	local PlotsFolder = workspace:FindFirstChild("GAME")
	PlotsFolder = PlotsFolder and PlotsFolder:FindFirstChild("Plots")
	local Plot = PlotsFolder and PlotsFolder:FindFirstChild(LocalPlayer.Name)
	local LandFolder = Plot and Plot:FindFirstChild("Land")

	if LandFolder then
		for _, Tile in ipairs(LandFolder:GetChildren()) do
			local Base = Tile:IsA("BasePart") and Tile or Tile.PrimaryPart
				or Tile:FindFirstChild("Land", true)
			if Base and Base:IsA("BasePart") then
				Land[#Land + 1] = Base
			end
		end
	end

	if #Land == 0 then
		return nil
	end

	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = Land

	local Result = workspace:Raycast(Ahead + Vector3.new(0, 20, 0), Vector3.new(0, -60, 0), Params)
	if Result then
		return Result.Position, Result.Instance
	end

	return nil
end

-- Whether the ghost's current spot would be accepted.
--
-- Mirrors the server's rules from the same config, so the colour is honest. The server still decides
-- on click - this only avoids showing green on something that would be refused.
-- Whether anything important overlaps the footprint.
--
-- A real BOX OVERLAP, not a distance between centres. The old test compared the drill's centre to
-- the node's centre, so a wide rock whose middle sat just outside the radius still overlapped the
-- drill visually - which is exactly the clipping that kept happening.
local function IsClearAt(Position, Model)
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

local function IsPlaceable(Position)
	if not Position then
		return false
	end

	local Plots = workspace:FindFirstChild("GAME")
	Plots = Plots and Plots:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	if not Plot then
		return false
	end

	-- On YOUR land, and on a tile you have unlocked.
	--
	-- The plot is found by NAME - Plots.<PlayerName> - which is how PlotExpansionController and
	-- PowerController both do it. My Owner-value lookup found nothing on the client, so nothing was
	-- ever on your land: no green, and the ghost frozen wherever it last was.
	local OnOwnLand = false
	local LandFolder = Plot:FindFirstChild("Land")
	if LandFolder then
		for _, Tile in ipairs(LandFolder:GetChildren()) do
			-- A tile is a MODEL with a Land part inside.
			local Part = Tile:IsA("BasePart") and Tile or Tile.PrimaryPart
				or Tile:FindFirstChild("Land", true)

			if Part and Part:IsA("BasePart") then
				local Local = Part.CFrame:PointToObjectSpace(Position)
				if math.abs(Local.X) <= Part.Size.X / 2 and math.abs(Local.Z) <= Part.Size.Z / 2 then
					OnOwnLand = true
					break
				end
			end
		end
	end
	if not OnOwnLand then
		return false
	end

	if Ghost and not IsClearAt(Position, Ghost) then
		return false
	end

	return true
end


function PlacementController.Cancel()
	if GhostConnection then
		GhostConnection:Disconnect()
		GhostConnection = nil
	end

	if Ghost then
		Ghost:Destroy()
		Ghost = nil
	end

	GhostHighlight = nil

	ActiveKey = nil
	IsValid = false

	if Prompt then
		Prompt.Visible = false
	end
end

function PlacementController.Begin(ItemKey)
	local Entry = PlaceableConfig.Items[ItemKey]
	if not Entry then
		return
	end

	-- Any placement already in progress is cancelled first, so two ghosts cannot exist at once.
	PlacementController.Cancel()

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local Game = Assets and Assets:FindFirstChild("GAME")
	local ModelFolder = Game and Game:FindFirstChild(Entry.ModelFolder)
	local Template = ModelFolder and ModelFolder:FindFirstChild(Entry.ModelName)
	if not Template then
		return
	end

	ActiveKey = ItemKey

	Ghost = Template:Clone()
	Ghost.Name = "PlacementGhost"

	for _, D in ipairs(Ghost:GetDescendants()) do
		if D:IsA("BasePart") then
			D.Anchored = true
			D.CanCollide = false
			D.CanQuery = false
			-- Left semi-transparent so it reads as a preview; the Highlight supplies the colour.
			D.Transparency = PlaceableConfig.GhostTransparency or 0
		elseif D:IsA("ParticleEmitter") then
			-- Off on the ghost: a preview spraying sparks reads as already working.
			D.Enabled = false
		end
	end

	-- Parented to WORKSPACE, not the camera.
	--
	-- A Highlight does not render for anything outside the workspace hierarchy, so a camera-parented
	-- ghost simply never tinted. Client-created instances do not replicate upward anyway, so the
	-- server still has no idea it exists - the camera was never what made it local.
	Ghost.Parent = workspace

	if Prompt then
		Prompt.Visible = true
	end

	GhostConnection = RunService.RenderStepped:Connect(function()
		if not Ghost or not Ghost.Parent then
			return
		end

		local Position, Surface = GetTargetPosition()
		if not Position then
			-- No ground under the spot at all - over a cliff edge, or off the island. The ghost keeps
			-- its last position and simply reads as invalid.
			IsValid = false
			Tint(Ghost, PlaceableConfig.InvalidColour or Color3.new(1, 0, 0))

			local Hint = Prompt and Prompt:FindFirstChild("Hint")
			if Hint then
				Hint.Text = "Cannot place here"
			end
			return
		end

		-- The preview sits exactly where the placed model will.
		Ghost:PivotTo(CFrame.new(Position + Vector3.new(0, GetPivotToBase(Ghost) + (PlaceableConfig.PlacementYOffset or 0), 0)))

		IsValid = IsPlaceable(Position)
		Tint(Ghost, IsValid and (PlaceableConfig.ValidColour or Color3.new(0, 1, 0))
			or (PlaceableConfig.InvalidColour or Color3.new(1, 0, 0)))

		local Hint = Prompt and Prompt:FindFirstChild("Hint")
		if Hint then
			Hint.Text = IsValid and PlaceVerb() or "Cannot place here"
		end

		-- The HOLDER is toggled, never the image inside it. Validity and platform each own their own
		-- Visible flag that way: KeybindIconManager hides the image off-console, this hides the whole
		-- thing when the spot is bad, and neither can overwrite the other's decision.
		local PlaceHint = Prompt and Prompt:FindFirstChild("PlaceHint")
		if PlaceHint then
			PlaceHint.Visible = IsValid

			-- The glyph sits to the LEFT of the hint line, so the line shifts right to make room for it
			-- and returns to centre when there is no glyph. Both conditions are needed: the holder is
			-- off when the spot is bad, and the image inside it is off on every platform but console.
			local Image = PlaceHint:FindFirstChild("Keybind")
			local GlyphShowing = PlaceHint.Visible and Image ~= nil and Image.Visible
			if Hint then
				local WantedX = GlyphShowing and HINT_X_WITH_GLYPH or HINT_X_CENTRED
				if Hint.Position.X.Scale ~= WantedX then
					Hint.Position = UDim2.new(WantedX, 0, Hint.Position.Y.Scale, Hint.Position.Y.Offset)
				end
			end
		end
	end)
end

local function TryPlace()
	if not Ghost or not ActiveKey or not IsValid then
		return
	end

	-- The GROUND point, not the ghost's raised pivot: the server raises it again, and sending the
	-- pivot would raise it twice.
	local Position = Ghost:GetPivot().Position - Vector3.new(0, GetPivotToBase(Ghost) + (PlaceableConfig.PlacementYOffset or 0), 0)
	local Key = ActiveKey

	-- Cancelled BEFORE the server replies, so a slow response cannot leave a ghost hanging or let a
	-- second click fire the same placement twice.
	PlacementController.Cancel()

	local Ok = PlaceRemote:InvokeServer(Key, Position)

	-- Played only on SUCCESS, so a refused placement is silent rather than sounding like it worked.
	if Ok then
		local Sfx = SoundService:FindFirstChild("SFX")
		local Template = Sfx and Sfx:FindFirstChild(PlaceableConfig.PlaceSoundName or "", true)
		if Template and Template:IsA("Sound") then
			local Sound = Template:Clone()
			Sound.Parent = SoundService
			Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
			Sound:Play()
		end
	end
end

function PlacementController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if PlaceableConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		Prompt = GameUI and GameUI:WaitForChild("PlacementPrompt", 10)

		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Placeables = Communication:WaitForChild("GAME"):WaitForChild("Placeables")
		PlaceRemote = Placeables:WaitForChild("Place")

		if Prompt then
			Prompt.Visible = false

			local Cancel = Prompt:FindFirstChild("Cancel")

			-- B on a pad, Esc on a keyboard, hidden on mobile - one ImageLabel, both keys.
			--
			-- ESCAPE WAS ADDED ONCE ITS GLYPH EXISTED. Before that this was bound to ButtonB alone, so a
			-- PC player got NO hint at all: the manager hides an image it has no art for, which is
			-- indistinguishable from "this platform has no key for it".
			local Keybind = Cancel and Cancel:FindFirstChild("Keybind")
			if Keybind and Keybind:IsA("ImageLabel") then
				KeybindIconManager.BindImageToKeybind(
					Keybind,
					{ Enum.KeyCode.ButtonB, Enum.KeyCode.Escape },
					false
				)
			end

			-- The trigger glyph above the hint line. Console only in practice - there is no keyboard art
			-- for a mouse click, so the manager hides it on PC and the full "Click to place" text stands
			-- on its own.
			local PlaceHint = Prompt:FindFirstChild("PlaceHint")
			local PlaceImage = PlaceHint and PlaceHint:FindFirstChild("Keybind")
			if PlaceImage and PlaceImage:IsA("ImageLabel") then
				KeybindIconManager.BindImageToKeybind(PlaceImage, { Enum.KeyCode.ButtonR2 }, false)
			end

			local Actual = Cancel and Cancel:FindFirstChild("ActualButton")
			if Actual then
				-- The UIScale, not the frame - the same rule as everywhere else.
				local Scale = Cancel:FindFirstChildOfClass("UIScale")
				MenuController.Buttonize(Actual, Scale or Cancel, 1.08, { IconRotation = false })

				Actual.Activated:Connect(function()
					PlacementController.Cancel()
				end)
			end
		end

		UserInputService.InputBegan:Connect(function(Input, Processed)
			if not Ghost then
				return
			end

			-- Processed means the click landed on UI - the cancel button, most likely - so it must
			-- not also place.
			if Processed then
				return
			end

			-- ButtonR2 places and ButtonB cancels, matching the swing input resource nodes already take
			-- and the B-to-close every menu already uses. The ghost is aimed with the CHARACTER's
			-- facing rather than the cursor, so console needs nothing else to place accurately.
			if Input.UserInputType == Enum.UserInputType.MouseButton1
				or Input.UserInputType == Enum.UserInputType.Touch then
				TryPlace()
			elseif Input.UserInputType == Enum.UserInputType.Gamepad1
				and Input.KeyCode == Enum.KeyCode.ButtonR2 then
				TryPlace()
			elseif Input.KeyCode == Enum.KeyCode.Escape
				or Input.KeyCode == Enum.KeyCode.ButtonB then
				PlacementController.Cancel()
			end
		end)
	end)
end

return PlacementController