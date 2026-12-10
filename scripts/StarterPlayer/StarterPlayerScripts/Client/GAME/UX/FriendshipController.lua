-- FriendshipController.luau
--
-- The daily friendship meter, shown at the top of the screen while you are standing on a friend's
-- island. Fells on their island fill it; filling it rewards you.
--
-- THE SERVER OWNS THE COUNT. This draws what it is told and asks when it needs to know - it never
-- counts swings itself, because a client that counted would be a client that could lie.
--
-- API:
--   FriendshipController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FriendshipConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("FriendshipConfig"))

local FriendshipController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Bar = nil
local RequestRemote = nil

-- What the server last told us, keyed by the island owner's UserId.
local Bars = {}

-- Whose island the player is standing on right now, or nil.
local CurrentOwner = nil

-- When the finished bar should come down. The completion is worth seeing, so the bar lingers rather
-- than vanishing on the last swing.
local HideAt = nil

-- Whose island the player is standing on.
--
-- RAYCAST DOWN, then walk up from whatever it hit looking for the plot's Owner value.
--
-- This is the same definition of ownership the SERVER uses - GetPlotOwner walks up for exactly this
-- ObjectValue - so the bar can never disagree with the thing that decides whether a swing counts.
--
-- It replaces a bounding box test that could never have worked: a player's plot is a FOLDER, and
-- GetBoundingBox only exists on a Model. The call errored every time, the pcall around it swallowed
-- the error, and this returned nil forever - so the bar simply never appeared.
local RayParams = RaycastParams.new()
RayParams.FilterType = Enum.RaycastFilterType.Exclude
RayParams.IgnoreWater = true

local function OwnerUnderfoot()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return nil
	end

	-- The character itself, or the ray hits their own legs.
	RayParams.FilterDescendantsInstances = { Character }

	-- Long enough to find the ground from a jump or the top of a ramp.
	local Result = workspace:Raycast(Root.Position, Vector3.new(0, -60, 0), RayParams)
	if not Result then
		return nil
	end

	local Current = Result.Instance
	while Current and Current ~= workspace do
		local Owner = Current:FindFirstChild("Owner")
		if Owner and Owner:IsA("ObjectValue") and Owner.Value then
			-- Their own island is not helping.
			if Owner.Value == LocalPlayer then
				return nil
			end
			return Owner.Value
		end
		Current = Current.Parent
	end

	return nil
end

local function Paint()
	if not Bar then
		return
	end

	if not CurrentOwner then
		Bar.Visible = false
		return
	end

	local Entry = Bars[CurrentOwner.UserId]
	if not Entry then
		-- Nothing known yet. The bar stays down rather than flashing an empty one, and the ask below
		-- fills it in a moment.
		Bar.Visible = false
		return
	end

	local Target = math.max(Entry.Target or 1, 1)
	local Count = math.clamp(Entry.Count or 0, 0, Target)

	Bar.Visible = true

	local Title = Bar:FindFirstChild("Title")
	if Title then
		Title.Text = Entry.Claimed and (FriendshipConfig.DoneTitle or "Thanks for helping!")
			or string.format(FriendshipConfig.Title or "Helping %s", CurrentOwner.DisplayName)
	end

	local Label = Bar:FindFirstChild("Label")
	if Label then
		Label.Text = Entry.Claimed and (FriendshipConfig.DoneLabel or "Reward claimed!")
			or string.format(FriendshipConfig.Label or "%d / %d", Count, Target)
	end

	local Fill = Bar:FindFirstChild("Fill", true)
	if Fill then
		-- Tweened rather than set: the fill moving is what tells the player the swing counted, and a
		-- jump reads as the bar glitching rather than as progress.
		TweenService:Create(Fill, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Size = UDim2.fromScale(Count / Target, 1) }):Play()
	end
end

function FriendshipController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if FriendshipConfig.Enabled == false then
		return
	end

	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local GameUI = PlayerGui:WaitForChild("GameUI", 20)
	Bar = GameUI and GameUI:WaitForChild("FriendshipBar", 20)
	if not Bar then
		warn("[FriendshipController] no FriendshipBar")
		return
	end
	Bar.Visible = false

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Friendship")
	RequestRemote = Folder:WaitForChild("Request")

	Folder:WaitForChild("State").OnClientEvent:Connect(function(OwnerId, Count, Target, Claimed, Rewards)
		if type(OwnerId) ~= "number" then
			return
		end

		local WasClaimed = Bars[OwnerId] and Bars[OwnerId].Claimed
		Bars[OwnerId] = { Count = Count, Target = Target, Claimed = Claimed }

		-- The finished bar lingers so the completion is seen, then comes down on its own.
		if Claimed and not WasClaimed then
			HideAt = os.clock() + (tonumber(FriendshipConfig.DoneSeconds) or 4)

			-- THE LOOT BANNER, borrowed from RewardsController rather than rebuilt: it already knows how
			-- to draw a reward tile with its rarity colours, and two banners in different styles for the
			-- same kind of moment would read as two different games.
			--
			-- The reward list only arrives on the push that COMPLETES the bar, so this cannot fire twice.
			if type(Rewards) == "table" and #Rewards > 0 then
				pcall(function()
					local Rewards2 = require(script.Parent.Parent:WaitForChild("Progression")
						:WaitForChild("RewardsController"))
					Rewards2.ShowLoot(Rewards,
						FriendshipConfig.LootTitle,
						tonumber(FriendshipConfig.LootSeconds) or 5)

					-- Fireworks round the player, the same ring the rewards menu uses. Filling a bar for
					-- somebody else is the biggest thing a helper does, and it should look like it.
					if FriendshipConfig.Fireworks ~= false then
						Rewards2.PlayFireworks()
					end
				end)
			end
		end

		if CurrentOwner and CurrentOwner.UserId == OwnerId then
			Paint()
		end
	end)

	-- Watched on a timer rather than every frame: standing still is the common case and a bounding
	-- box test per plot per frame would be work for nothing.
	task.spawn(function()
		while true do
			task.wait(0.4)

			local Owner = OwnerUnderfoot()
			if Owner ~= CurrentOwner then
				CurrentOwner = Owner
				HideAt = nil

				if Owner then
					-- ASKED FOR on arrival, so a bar filled earlier this session is drawn at its real
					-- value rather than starting from zero.
					RequestRemote:FireServer(Owner.UserId)
				end

				Paint()
			end

			-- A finished bar comes down after its moment, without hiding one that is still filling.
			if HideAt and os.clock() >= HideAt then
				HideAt = nil
				Bar.Visible = false
			end
		end
	end)
end

return FriendshipController
