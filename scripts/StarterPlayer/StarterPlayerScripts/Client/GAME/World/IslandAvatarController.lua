-- IslandAvatarController.luau (v3.9.202)
-- The owner's avatar, as a circle floating above every island.
--
-- Marc: "can you add people's avatar as a circle on top of their islands".
--
-- CLIENT-ONLY AND BUILT IN CODE. Each client draws its own copy over every owned plot; nothing is
-- replicated and no remote is involved. The owner comes from the plot folder's Owner ObjectValue - the
-- same definition of ownership the server and FriendshipController use - and the circle is anchored
-- to the plot's Origin part, the centre of the starting tile.
--
-- The picture is an rbxthumb:// URL rather than GetUserThumbnailAsync: it needs no yield and no
-- pcall, and the engine fetches and caches it like any other image.
--
-- Retried on a slow timer rather than wired to events: plots are built and torn down as players come
-- and go, and one pass every couple of seconds over at most six plots costs nothing.
--
-- API:
--   IslandAvatarController.Start()

local Players = game:GetService("Players")

local IslandAvatarController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

-- Tuning. Studs, because a BillboardGui sized in scale is sized in studs: the circle shrinks with
-- distance like a real object and reads as belonging to that island rather than to the screen.
local GUI_NAME = "_IslandAvatar"
local HEIGHT_STUDS = 60 -- above Origin, which sits a little below the tile surface
local SIZE_STUDS = 16
local MAX_DISTANCE = 1500
local REFRESH_SECONDS = 2

local function HeadshotUrl(UserId)
	return string.format("rbxthumb://type=AvatarHeadShot&id=%d&w=420&h=420", UserId)
end

local function Build(Origin, Owner)
	local Billboard = Instance.new("BillboardGui")
	Billboard.Name = GUI_NAME
	Billboard.Adornee = Origin
	Billboard.Size = UDim2.fromScale(SIZE_STUDS, SIZE_STUDS)
	Billboard.StudsOffsetWorldSpace = Vector3.new(0, HEIGHT_STUDS, 0)
	Billboard.MaxDistance = MAX_DISTANCE
	Billboard.LightInfluence = 0
	Billboard.AlwaysOnTop = false
	Billboard.ResetOnSpawn = false
	Billboard:SetAttribute("UserId", Owner.UserId)

	-- JUST THE AVATAR (Marc, v3.9.203): "just keep the avatar make the background transparent". The
	-- white ring, its stroke and the face's backdrop are gone - only the headshot itself draws, and the
	-- headshot image has its own transparent background.
	local Face = Instance.new("ImageLabel")
	Face.Name = "Face"
	Face.Size = UDim2.fromScale(1, 1)
	Face.BackgroundTransparency = 1
	Face.BorderSizePixel = 0
	Face.ScaleType = Enum.ScaleType.Fit
	Face.Image = HeadshotUrl(Owner.UserId)
	Face.Parent = Billboard

	-- Parented to the Origin part, so it is destroyed with the plot when its owner leaves.
	Billboard.Parent = Origin
	return Billboard
end

local function Refresh()
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	if not Plots then
		return
	end

	for _, Plot in ipairs(Plots:GetChildren()) do
		local OwnerValue = Plot:FindFirstChild("Owner")
		local Origin = Plot:FindFirstChild("Origin")
		if OwnerValue and OwnerValue:IsA("ObjectValue") and Origin and Origin:IsA("BasePart") then
			local Owner = OwnerValue.Value
			local Existing = Origin:FindFirstChild(GUI_NAME)

			if Owner and Owner:IsA("Player") then
				-- Rebuilt if the plot changed hands, so a reused plot never shows the last owner's face.
				if Existing and Existing:GetAttribute("UserId") ~= Owner.UserId then
					Existing:Destroy()
					Existing = nil
				end
				if not Existing then
					Build(Origin, Owner)
				end
			elseif Existing then
				Existing:Destroy()
			end
		end
	end
end

function IslandAvatarController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		while true do
			local Ok, Err = pcall(Refresh)
			if not Ok then
				warn("[IslandAvatarController] " .. tostring(Err))
			end
			task.wait(REFRESH_SECONDS)
		end
	end)
end

return IslandAvatarController
