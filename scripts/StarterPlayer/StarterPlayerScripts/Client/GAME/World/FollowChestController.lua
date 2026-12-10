-- FollowChestController.luau
-- The panel on the Follow Chest: press once to be told who to follow, again after the wait to claim.
--
-- THE PANEL ONLY. The name, the timer and whether it has been claimed are all the server's and all on
-- the profile - this shows what it is told and asks for a press.
--
-- API:
--   FollowChestController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FollowChestConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("FollowChestConfig"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local UiSfx = require(Shared:WaitForChild("UiSfx"))

local ClientRoot = script.Parent.Parent.Parent
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local RewardsController = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Progression"):WaitForChild("RewardsController"))

local FollowChestController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Panel = nil
-- WEAK KEYS (v3.9.144) - see the note in ExclusiveShopController. A "have I wired this" guard must not
-- outlive the button it is guarding, and RivetUI buttons are destroyed on every respawn.
local Buttonized = setmetatable({}, { __mode = "k" })

local State = { Enabled = false, Claimed = false, Name = nil }
local Despawned = false

-- A BillboardGui in the world receives no input at all - it has to live in PlayerGui with an Adornee.
-- The group chest's panel learned this the hard way; the same applies here.
local PANEL_GUI_NAME = "_FollowChestPanel"

local function FindPanel()
	if Panel and Panel.Parent then
		return Panel
	end

	local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")

	local Adopted = Gui and Gui:FindFirstChild(PANEL_GUI_NAME)
	if Adopted and Adopted:IsA("BillboardGui") then
		if Adopted.Adornee and Adopted.Adornee.Parent then
			Panel = Adopted:FindFirstChild("Panel")
			return Panel
		end
		Adopted:Destroy()
	end

	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	local Land = Plot and Plot:FindFirstChild("Land")
	if not Land then
		return nil
	end

	local Chest = Land:FindFirstChild(FollowChestConfig.ChestName, true)
	local Anchor = Chest and Chest:FindFirstChild(FollowChestConfig.PanelName)
	local Billboard = Anchor and Anchor:FindFirstChildOfClass("BillboardGui")
	if not (Billboard and Gui) then
		return nil
	end

	Billboard.Name = PANEL_GUI_NAME
	Billboard.Adornee = Anchor
	-- ResetOnSpawn is inherited true and would silently delete the panel on every death.
	Billboard.ResetOnSpawn = false
	Billboard.Parent = Gui

	Panel = Billboard:FindFirstChild("Panel")
	return Panel
end

local function FillPreview(P)
	local Preview = P:FindFirstChild("Preview")
	local Template = Preview and Preview:FindFirstChild("IconTemplate")
	if not Preview or not Template or Preview:GetAttribute("Filled") then
		return
	end
	Preview:SetAttribute("Filled", true)

	for _, Child in ipairs(Preview:GetChildren()) do
		if Child:IsA("GuiObject") and Child ~= Template then
			Child:Destroy()
		end
	end

	local Rewards = FollowChestConfig.Rewards
	local Width = 1 / math.max(1, #Rewards)

	for Index, Entry in ipairs(Rewards) do
		local Cell = Template:Clone()
		Cell.Name = "Icon" .. Index
		Cell.Visible = true
		Cell.LayoutOrder = Index
		Cell.Size = UDim2.new(Width - 0.02, 0, 1, 0)

		local Catalog = ItemCatalog.Items[Entry.Name]
		local Icon = Cell:FindFirstChild("Icon")
		if Icon then
			Icon.Image = (Catalog and Catalog.Image) or ""
		end

		local Count = Cell:FindFirstChild("Count")
		if Count then
			-- Fixed rewards, so this is an amount rather than the group chest's odds.
			Count.Text = "x" .. tostring(Entry.Amount or 1)
		end

		Cell.Parent = Preview
	end
end

-- Fades a chest out and removes it, on this client only.
--
-- LOCAL ONLY. The client cannot remove a replicated model for everyone, and should not - the server
-- owns the world. Destroying it here is what makes it gone for THIS player.
local function FadeOut(Chest)
	local Seconds = tonumber(FollowChestConfig.FadeSeconds) or 1.2
	local Info = TweenInfo.new(Seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

	for _, Descendant in ipairs(Chest:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			-- Stops it being walked into while it is going.
			Descendant.CanCollide = false
			Descendant.CanQuery = false
			TweenService:Create(Descendant, Info, { Transparency = 1 }):Play()
		end
	end

	Debris:AddItem(Chest, Seconds + 0.2)
end

-- THE CHEST GOES, once and for good. Faded rather than removed outright, so the reward reads as having
-- come out of it. On their next join the claimed flag means this controller hides it immediately.
local function Despawn()
	if Despawned then
		return
	end
	Despawned = true

	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	local Land = Plot and Plot:FindFirstChild("Land")
	local Chest = Land and Land:FindFirstChild(FollowChestConfig.ChestName, true)

	-- The panel first, so it does not hang in the air over a fading chest.
	local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local Billboard = Gui and Gui:FindFirstChild(PANEL_GUI_NAME)
	if Billboard then
		Billboard.Enabled = false
	end

	if not Chest then
		return
	end

	FadeOut(Chest)
end

local function Refresh()
	local P = FindPanel()
	if not P then
		return
	end

	FillPreview(P)

	local Text = FollowChestConfig.Text
	local Button = P:FindFirstChild("ActionButton")
	local Label = Button and Button:FindFirstChild("TextLabel")
	local Status = P:FindFirstChild("Status")

	if State.Claimed then
		-- Already taken, on a previous session. Gone without ceremony - the fireworks belong to the
		-- moment it was claimed, not to every join afterwards.
		Despawn()
		return
	end

	if not State.Enabled then
		if Button then Button.Visible = false end
		if Status then Status.Text = "" end
		return
	end

	if Button then Button.Visible = true end

	local Name = State.Name

	-- NO COUNTDOWN ANYWHERE.
	--
	-- The button reads CLAIM and the status names who to follow, from the first moment to the last. A
	-- visible timer would tell the player the wait is all there is - that nothing is being checked and
	-- they only have to outlast it. Pressing early gets a toast asking them to follow instead, which is
	-- the behaviour that actually sends someone to the profile.
	--
	-- The client is not even told how long is left; the server holds that and answers each press.
	if Status then
		Status.Text = Name and string.format(Text.Prompt, Name) or "Follow for a free reward!"
	end
	if Label then
		Label.Text = Text.ButtonReady
	end
end

-- NOBODY ELSE'S CHEST SHOWS A PANEL (Marc, v3.9.196): "remove the follower chest panel for other players
-- that are on somebody else's island".
--
-- Only the LOCAL player's panel is ever adopted and drawn by this file; every other island's chest keeps
-- its authored billboard in workspace, so a visitor saw the untouched template - a CLAIM button that
-- does nothing for them (the server answers presses about the presser's own chest). Switched off here,
-- on this client only.
--
-- The billboard is remembered per plot (weak keys, so a plot that is torn down takes its entry with it)
-- because the chest is found with a recursive search, which is not something to repeat every second.
local ForeignBillboards = setmetatable({}, { __mode = "k" })

-- A CLAIMED CHEST IS GONE FOR VISITORS TOO (v3.9.513) [Marc: "if you claimed your follower chest it should not be
-- visible for other people"]. FollowRewardService flags the owner's plot (FollowChestClaimed); this removes that
-- plot's chest here, faded so a visitor watching the claim sees it go. A removed chest is not looked for again
-- for RECHECK_SECONDS (the search is recursive), but is looked for again after, in case the land was rebuilt.
local CLAIMED_ATTRIBUTE = "FollowChestClaimed"
local RECHECK_SECONDS = 10
local ForeignCleared = setmetatable({}, { __mode = "k" }) -- [Plot] = os.clock() it was last cleared

local function HideForeignPanels()
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	if not Plots then
		return
	end

	for _, Plot in ipairs(Plots:GetChildren()) do
		if Plot.Name ~= LocalPlayer.Name and Plot:GetAttribute(CLAIMED_ATTRIBUTE) == true then
			local Last = ForeignCleared[Plot]
			if not Last or os.clock() - Last >= RECHECK_SECONDS then
				ForeignCleared[Plot] = os.clock()
				local Land = Plot:FindFirstChild("Land")
				local Chest = Land and Land:FindFirstChild(FollowChestConfig.ChestName, true)
				if Chest and not Chest:GetAttribute("_Fading") then
					Chest:SetAttribute("_Fading", true)
					FadeOut(Chest)
				end
			end
		elseif Plot.Name ~= LocalPlayer.Name then
			local Billboard = ForeignBillboards[Plot]
			if not (Billboard and Billboard.Parent) then
				local Land = Plot:FindFirstChild("Land")
				local Chest = Land and Land:FindFirstChild(FollowChestConfig.ChestName, true)
				local Anchor = Chest and Chest:FindFirstChild(FollowChestConfig.PanelName)
				Billboard = Anchor and Anchor:FindFirstChildOfClass("BillboardGui")
				ForeignBillboards[Plot] = Billboard
			end

			if Billboard and Billboard.Enabled then
				Billboard.Enabled = false
			end
		end
	end
end

local function WireButton()
	local P = FindPanel()
	local Button = P and P:FindFirstChild("ActionButton")
	local Actual = Button and Button:FindFirstChild("ActualButton")
	if not (Actual and Actual:IsA("GuiButton")) or Buttonized[Actual] then
		return
	end

	Buttonized[Actual] = true
	local Scale = Button:FindFirstChildOfClass("UIScale")
	pcall(MenuController.Buttonize, Actual, Scale or Button, 1.06, { IconRotation = false })

	Actual.Activated:Connect(function()
		pcall(UiSfx.PlayClick)

		-- Fired unconditionally. The button's label is a hint; the server decides which of the three
		-- things a press means.
		local Communication = ReplicatedStorage:FindFirstChild("Communication")
		local Folder = Communication and Communication.GAME:FindFirstChild("FollowChest")
		local Remote = Folder and Folder:FindFirstChild("Press")
		if Remote then
			Remote:FireServer()
		end
	end)
end

function FollowChestController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if FollowChestConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local Folder = ReplicatedStorage:WaitForChild("Communication")
			:WaitForChild("GAME"):WaitForChild("FollowChest")

		Folder:WaitForChild("State").OnClientEvent:Connect(function(New)
			if typeof(New) ~= "table" then
				return
			end

			State = New

			WireButton()
			Refresh()
		end)

		Folder:WaitForChild("Claimed").OnClientEvent:Connect(function(Rewards)
			pcall(function()
				RewardsController.ShowLoot(
					Rewards,
					FollowChestConfig.LootTitle or "Thanks for following!",
					tonumber(FollowChestConfig.LootHoldSeconds) or 5
				)
			end)
			pcall(RewardsController.PlayFireworks)
			pcall(UiSfx.Play, "Fireworks")

			Despawn()
		end)

		-- The panel arrives with the plot, so the wiring is retried alongside the countdown.
		while true do
			task.wait(1)
			WireButton()
			Refresh()
			pcall(HideForeignPanels)
		end
	end)
end

return FollowChestController
