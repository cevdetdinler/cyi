-- GroupChestController.luau
-- The panel on the Group Chest: join the group, then claim once a day.
--
-- THE PANEL ONLY. Membership, the cooldown and the roll are all the server's - this shows what it is
-- told and asks for a claim. A client that decided any of those would be a client that decided its own
-- prizes.
--
-- API:
--   GroupChestController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local GroupService = game:GetService("GroupService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GroupRewardConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("GroupRewardConfig"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local UiSfx = require(Shared:WaitForChild("UiSfx"))

local ClientRoot = script.Parent.Parent.Parent
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
-- The same loot banner every other reward in the game uses, so a daily claim looks like a reward
-- rather than an item silently appearing in the inventory.
local RewardsController = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Progression"):WaitForChild("RewardsController"))
-- For the one outcome of the join prompt the panel cannot show on its own - see PromptJoin.
local Notify = require(ClientRoot:WaitForChild("GAME"):WaitForChild("UX"):WaitForChild("Notify"))

local GroupChestController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Panel = nil
local ClaimRemote = nil

-- A BILLBOARD IN THE WORLD RECEIVES NO INPUT AT ALL.
--
-- Measured and documented at length in ProcessorPanelController: a BillboardGui parented into workspace
-- gives its buttons no click and not even a hover, GuiState never leaves Idle, however Active,
-- AlwaysOnTop and the adornee part's CanQuery are set. The SAME billboard parented into PlayerGui with
-- Adornee pointing back at the world part gets ordinary GUI input.
--
-- So the panel is MOVED into PlayerGui on first bind. It draws in exactly the same place because the
-- Adornee puts it back on the chest, and the whole authored panel travels with it - nothing about the
-- look is rebuilt here. This is the same trick every processor panel already uses, and it is why those
-- buttons work and this one did not.
local PANEL_GUI_NAME = "_GroupChestPanel"

local function AdoptBillboard(Billboard, Anchor)
	local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not (Billboard and Anchor and Gui) then
		return Billboard
	end

	if Billboard.Parent == Gui then
		Billboard.Adornee = Anchor
		return Billboard
	end

	Billboard.Name = PANEL_GUI_NAME
	Billboard.Adornee = Anchor
	-- WITHOUT THIS THE PANEL DIES ON RESPAWN. ResetOnSpawn is inherited from LayerCollector and the
	-- authored billboard carries it true - harmless in workspace, fatal in PlayerGui, where every death
	-- would silently delete the panel.
	Billboard.ResetOnSpawn = false
	Billboard.Parent = Gui

	return Billboard
end

-- Whatever the server last said. Held so the per-second countdown can tick without another round trip.
local State = { Enabled = false, Member = false, CooldownLeft = nil }
local CooldownEndsAt = nil

-- WEAK KEYS (v3.9.144) - see the note in ExclusiveShopController. A "have I wired this" guard must not
-- outlive the button it is guarding, and RivetUI buttons are destroyed on every respawn.
local Buttonized = setmetatable({}, { __mode = "k" })
local HoverScale = 1.06
local ButtonOptions = { IconRotation = false }

local function FindPanel()
	if Panel and Panel.Parent then
		return Panel
	end

	local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")

	-- Already adopted by an earlier pass? Only if it still adorns something that exists - a rebuilt plot
	-- leaves the old one pointing at a destroyed part, where it draws nowhere and never recovers.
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

	-- Searched rather than addressed by coords: the chest sits on one tile today, and hunting for it by
	-- name means moving it in Studio does not break this.
	local Chest = Land:FindFirstChild(GroupRewardConfig.ChestName, true)
	local Anchor = Chest and Chest:FindFirstChild(GroupRewardConfig.PanelName)
	local Billboard = Anchor and Anchor:FindFirstChildOfClass("BillboardGui")
	if not Billboard then
		return nil
	end

	-- Moved into PlayerGui so its buttons can actually be pressed. See the note above.
	Billboard = AdoptBillboard(Billboard, Anchor)

	Panel = Billboard and Billboard:FindFirstChild("Panel") or nil
	return Panel
end

local function FormatClock(Seconds)
	Seconds = math.max(0, math.floor(Seconds))
	local Hours = math.floor(Seconds / 3600)
	local Minutes = math.floor((Seconds % 3600) / 60)

	if Hours > 0 then
		return string.format("%dh %dm", Hours, Minutes)
	end
	return string.format("%dm", math.max(1, Minutes))
end

-- THE PREVIEW ROW: every reward in the pool, with its odds.
--
-- IT USED TO SHOW THREE OF SEVEN, which was the bug: a player saw three icons, claimed, and got one of
-- the four things that were never on the panel. Three named examples cannot describe a seven entry
-- pool, and picking which three to show was always going to mislead.
--
-- So it shows them ALL, and the count under each is its CHANCE rather than an amount - what a player
-- wants off this panel is "what can I get and how likely is it", not how many of one thing.
--
-- Built from the pool itself, so retuning weights or adding a reward updates the chest with no second
-- list to keep in step.
local function FillPreview(P)
	local Preview = P:FindFirstChild("Preview")
	local Template = Preview and Preview:FindFirstChild("IconTemplate")
	if not Preview or not Template then
		return
	end

	-- Once only: the pool does not change while the game runs, and rebuilding this every second would
	-- throw the cells away each frame.
	if Preview:GetAttribute("Filled") then
		return
	end
	Preview:SetAttribute("Filled", true)

	-- The authored Icon1..3 go: the row is generated now, and leaving them would show the old three
	-- twice over.
	for _, Child in ipairs(Preview:GetChildren()) do
		if Child:IsA("GuiObject") and Child ~= Template then
			Child:Destroy()
		end
	end

	local Pool = GroupRewardConfig.LootPool or {}
	local Total = GroupRewardConfig.GetTotalWeight()
	if Total <= 0 then
		return
	end

	-- Rarest last, so the eye lands on the common ones first and the jackpot reads as the end of a
	-- scale rather than just another icon.
	local Sorted = {}
	for _, Entry in ipairs(Pool) do
		table.insert(Sorted, Entry)
	end
	table.sort(Sorted, function(A, B)
		return (tonumber(A.Weight) or 0) > (tonumber(B.Weight) or 0)
	end)

	-- Sized to fit however many there are, rather than assuming three.
	local Layout = Preview:FindFirstChildOfClass("UIListLayout")
	local Width = 1 / math.max(1, #Sorted)
	if Layout then
		Layout.Padding = UDim.new(0.01, 0)
	end

	for Index, Entry in ipairs(Sorted) do
		local Cell = Template:Clone()
		Cell.Name = "Icon" .. Index
		Cell.Visible = true
		Cell.LayoutOrder = Index
		Cell.Size = UDim2.new(Width - 0.012, 0, 1, 0)

		local Icon = Cell:FindFirstChild("Icon")
		if Icon then
			local Catalog = ItemCatalog.Items[Entry.Name]
			Icon.Image = (Catalog and Catalog.Image)
				or GroupRewardConfig.CurrencyIcons[Entry.Name]
				or ""
		end

		local Count = Cell:FindFirstChild("Count")
		if Count then
			-- The CHANCE, not the amount. Rounded to whole percent: a chest panel is not the place for
			-- 15.9%, and the difference between 16 and 15.9 is not something a player can act on.
			Count.Text = string.format("%d%%", math.floor((Entry.Weight / Total) * 100 + 0.5))
		end

		Cell.Parent = Preview
	end
end

local function Refresh()
	local P = FindPanel()
	if not P then
		return
	end

	FillPreview(P)

	local Text = GroupRewardConfig.Text
	local Join = P:FindFirstChild("JoinButton")
	local Claim = P:FindFirstChild("ClaimButton")
	local Status = P:FindFirstChild("Status")

	if not State.Enabled then
		-- No group configured yet. The chest stays visible but says nothing it cannot deliver.
		if Join then Join.Visible = false end
		if Claim then Claim.Visible = false end
		if Status then Status.Text = Text.Disabled end
		return
	end

	-- THE JOIN BUTTON DISAPPEARS ONCE THEY ARE IN. It is the whole point of the chest for a
	-- non-member and pure clutter for everyone else.
	if Join then
		Join.Visible = not State.Member
	end
	if Claim then
		Claim.Visible = State.Member
	end

	if not State.Member then
		if Status then Status.Text = Text.JoinPrompt end
		return
	end

	local Left = CooldownEndsAt and (CooldownEndsAt - os.time()) or nil
	if Left and Left > 0 then
		if Status then Status.Text = string.format(Text.Claimed, FormatClock(Left)) end
		if Claim then
			local Label = Claim:FindFirstChild("TextLabel")
			if Label then Label.Text = FormatClock(Left) end
		end
	else
		if Status then Status.Text = Text.MemberPrompt end
		if Claim then
			local Label = Claim:FindFirstChild("TextLabel")
			if Label then Label.Text = Text.ClaimButton end
		end
	end
end

-- Roblox's own group-join prompt (GroupService:PromptJoinAsync -> Enum.GroupMembershipStatus), which
-- the player completes without leaving the experience.
--
-- SHARED BY BOTH BUTTONS as of v3.9.153. It used to live inside the JoinButton handler alone, which
-- covered the case where the panel already knows they are not a member - but not the case where they
-- press CLAIM and the server disagrees. See the ClaimButton handler below.
-- ONE PROMPT AT A TIME. PromptJoinAsync YIELDS until the prompt closes, and a second call while one
-- is still open throws "Join prompt is already in progress" - seven of those in the live error log.
-- Two presses is all it takes, and since v3.9.153 BOTH buttons route here, so pressing JOIN and then
-- CLAIM does it as well.
--
-- Nothing was ever broken for the player - the pcall below caught the throw - but the second press
-- did nothing and the log filled up. Guarded on the prompt being open rather than debounced on a
-- timer, because the prompt's own lifetime is exactly the window that must not overlap.
local PromptOpen = false

local function PromptJoin()
	local GroupId = math.floor(tonumber(GroupRewardConfig.GroupId) or 0)
	if GroupId <= 0 or PromptOpen then
		return
	end

	PromptOpen = true
	local Ok, Result = pcall(function()
		return GroupService:PromptJoinAsync(GroupId)
	end)
	PromptOpen = false

	-- A FAILED prompt is worth logging, because it is invisible to the player and looks exactly like a
	-- dead button.
	if not Ok then
		warn("[GroupChest] PromptJoinAsync failed: " .. tostring(Result))
		return
	end

	-- JOINED RESOLVES ITSELF and needs nothing here: the server re-polls membership with a live
	-- GetGroupsAsync every few seconds, so the panel flips to CLAIM on its own.
	--
	-- A PENDING REQUEST DOES NOT, and that is the one outcome the panel cannot explain. On an
	-- approval-gated group the prompt closes, nothing visibly happens, and the chest goes on saying
	-- "Join for 2x offline earnings!" until a human approves the request - which reads as the button
	-- being broken. GroupRewardConfig.Text.Pending was authored for exactly this and had never been
	-- shown anywhere in the game.
	if Result == Enum.GroupMembershipStatus.JoinRequestPending then
		Notify.Info(GroupRewardConfig.Text.Pending or "Request sent - waiting for approval")
	end
end

-- NOBODY ELSE'S CHEST SHOWS A PANEL (Marc, v3.9.196) - the same fix as FollowChestController.
--
-- Only the LOCAL player's panel is adopted and drawn by this file; every other island's chest kept its
-- authored billboard in workspace, so a visitor saw the untouched template with buttons that do nothing
-- for them. Switched off here, on this client only. The billboard is remembered per plot (weak keys)
-- because finding the chest is a recursive search.
local ForeignBillboards = setmetatable({}, { __mode = "k" })

local function HideForeignPanels()
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	if not Plots then
		return
	end

	for _, Plot in ipairs(Plots:GetChildren()) do
		if Plot.Name ~= LocalPlayer.Name then
			local Billboard = ForeignBillboards[Plot]
			if not (Billboard and Billboard.Parent) then
				local Land = Plot:FindFirstChild("Land")
				local Chest = Land and Land:FindFirstChild(GroupRewardConfig.ChestName, true)
				local Anchor = Chest and Chest:FindFirstChild(GroupRewardConfig.PanelName)
				Billboard = Anchor and Anchor:FindFirstChildOfClass("BillboardGui")
				ForeignBillboards[Plot] = Billboard
			end

			if Billboard and Billboard.Enabled then
				Billboard.Enabled = false
			end
		end
	end
end

local function WireButtons()
	local P = FindPanel()
	if not P then
		return
	end

	for Name, Handler in pairs({
		JoinButton = PromptJoin,

		ClaimButton = function()
			-- NOT A MEMBER? PROMPT, DO NOT ASK [Marc, v3.9.153].
			--
			-- The claim button is hidden for non-members, so normally this cannot be reached - but the
			-- panel draws from the LAST PUSHED STATE, and between someone leaving the group and the
			-- server's next poll the button is still up. Pressing it then fired a request the server
			-- could only refuse, and its refusal is a bare state push: the button silently vanishes with
			-- nothing said. Prompting instead turns that dead end into the thing they actually need.
			--
			-- Checked against the panel's own state rather than asking the server, because the answer is
			-- already here and a round trip would put the prompt a second after the press.
			if State.Member ~= true then
				PromptJoin()
				return
			end

			-- Otherwise fired unconditionally. The button being visible is a hint, not permission - the
			-- server re-checks membership and the cooldown before it pays anything.
			local Communication = ReplicatedStorage:FindFirstChild("Communication")
			local Folder = Communication and Communication.GAME:FindFirstChild("GroupReward")
			local Remote = Folder and Folder:FindFirstChild("RequestClaim")
			if Remote then
				Remote:FireServer()
			end
		end,
	}) do
		local Button = P:FindFirstChild(Name)
		local Actual = Button and Button:FindFirstChild("ActualButton")
		local Scale = Button and Button:FindFirstChildOfClass("UIScale")

		if Actual and Actual:IsA("GuiButton") and not Buttonized[Actual] then
			Buttonized[Actual] = true
			pcall(MenuController.Buttonize, Actual, Scale or Button, HoverScale, ButtonOptions)
			Actual.Activated:Connect(function()
				pcall(UiSfx.PlayClick)
				Handler()
			end)
		end
	end
end

function GroupChestController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if GroupRewardConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Folder = Communication:WaitForChild("GAME"):WaitForChild("GroupReward")

		Folder:WaitForChild("State").OnClientEvent:Connect(function(New)
			if typeof(New) ~= "table" then
				return
			end

			State = New

			-- Turned into an absolute stamp so the countdown can tick locally between pushes rather than
			-- sitting still for six seconds at a time.
			CooldownEndsAt = New.CooldownLeft and (os.time() + New.CooldownLeft) or nil

			WireButtons()
			Refresh()
		end)

		ClaimRemote = Folder:WaitForChild("Claimed")
		ClaimRemote.OnClientEvent:Connect(function(Reward)
			if typeof(Reward) ~= "table" then
				return
			end

			-- THROUGH RewardsController, not a popup of our own. It is what the Magic Mega Tree, the
			-- lucky pack and every other payout already use, so a group claim reads as the same kind of
			-- event rather than a one-off.
			pcall(function()
				RewardsController.ShowLoot(
					{ { Type = Reward.Type, Name = Reward.Name, Amount = Reward.Amount } },
					GroupRewardConfig.Text.ClaimedTitle or "Daily Group Reward!",
					tonumber(GroupRewardConfig.LootHoldSeconds) or 5
				)
			end)

			-- FIREWORKS EVERY CLAIM.
			--
			-- ShowLoot only puts the banner up - the fireworks live on the reward-track path, so a claim
			-- got the banner and none of the celebration. Called separately rather than folded into
			-- ShowLoot, because plenty of things show loot that should NOT set off fireworks.
			pcall(RewardsController.PlayFireworks)
			pcall(UiSfx.Play, "Fireworks")
		end)

		-- The panel is created with the plot, which may arrive after this runs, so the wiring is retried
		-- alongside the countdown rather than once at startup.
		while true do
			task.wait(1)
			WireButtons()
			Refresh()
			pcall(HideForeignPanels)
		end
	end)
end

return GroupChestController
