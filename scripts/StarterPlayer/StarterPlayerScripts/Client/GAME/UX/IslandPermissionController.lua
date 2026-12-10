-- IslandPermissionController.luau
--
-- The Island Access menu: a toggle per player that lets them work on your island.
--
-- ONE ROW PER PLAYER IN THE SERVER, PLUS ONE PER STANDING GRANT. Access has been saved rather than
-- session-only since v3.9.23, so a friend can hold access while being nowhere near the game - and a
-- grant with no row is a grant that can never be taken back. Those rows resolve their own name and
-- avatar from the user id, because there is no Player instance to read them off.
--
-- A permitted player can chop and mine your nodes, and THE DROPS COME TO YOU. This header said they
-- kept them until v3.9.24, which was wrong and had been for a long time - ResourceNodeService pays the
-- plot's owner, and its client withholds the material pop and the fruit pickup from a helper so they
-- are never shown materials that went into somebody else's bag. What the helper gets is the swing, the
-- sound and credit on the friendship meter.
--
-- TWO TOGGLES PER ROW SINCE v3.9.486 [Marc: "make a new permission for decorations"]: HELP (chop and mine,
-- as before) and DECORATE (place and pick up decorations on your island). Granted and revoked separately;
-- the State line says which the player holds. See IslandPermissionService.
--
-- DRAWS FROM THE SERVER, NEVER FROM ITS OWN GUESS. Pressing a toggle asks the server to change
-- something and does nothing else; the row repaints when the state comes back. A press that the server
-- refuses therefore shows as nothing happening, rather than as a row that lies.
--
-- API:
--   IslandPermissionController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SocialService = game:GetService("SocialService")

local ClientRoot = script.Parent.Parent.Parent
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UiSfx = require(Shared:WaitForChild("UiSfx"))

local IslandPermissionController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local HoverScale = 1.08
local ButtonOptions = { IconRotation = false }

local Menu = nil
local Hold = nil
local Template = nil
local SetRemote = nil
local HudIcon = nil
local VisibleWatched = false

-- The bar icon swaps while the menu is up, so the button shows its own state rather than the player
-- having to look at the screen to know. Same pattern as the other five bar buttons.
local ClosedIcon = "rbxassetid://131091192372443"
local OpenIcon = "rbxassetid://122976060211691"

local function ApplyHudIcon()
	if HudIcon and Menu then
		HudIcon.Image = Menu.Visible and OpenIcon or ClosedIcon
	end
end

-- Roblox's own invite prompt, opened from the button under the list.
--
-- PromptGameInvite THROWS on a platform or account where invites are unavailable, rather than
-- returning false - so it is guarded by CanSendGameInviteAsync and wrapped besides. Unguarded that is
-- an error in the output and a button that looks broken.
local function PromptInvite()
	local Ok, CanInvite = pcall(function()
		return SocialService:CanSendGameInviteAsync(LocalPlayer)
	end)

	if not Ok or not CanInvite then
		return
	end

	pcall(function()
		SocialService:PromptGameInvite(LocalPlayer)
	end)
end

-- Who the local player has granted, by UserId. Server truth, replaced wholesale on every push.
local GrantedIds = {}
-- The same for the decoration permission (v3.9.486).
local DecorIds = {}

-- Display names for granted players who are not in the server, by UserId. GetNameFromUserIdAsync is
-- the only route to a name for an account that is not here, and it is a web call - so it is asked
-- once per id and kept, rather than on every repaint.
local Names = {}

local function NameFor(UserId)
	local Player = Players:GetPlayerByUserId(UserId)
	if Player then
		return Player.DisplayName
	end

	return Names[UserId]
end

-- Rows currently drawn, by UserId, so a repaint updates them rather than rebuilding the list. A
-- rebuild would destroy the row under the cursor mid-hover, which is the flicker the inventory grid
-- was rewritten to avoid.
local Rows = {}

-- The two looks a toggle can wear, read from ATTRIBUTES on the template rather than held as colours
-- here. Restyling either button in Studio therefore changes what the controller paints, with no code
-- change - and there is only one copy of the palette rather than two that can drift.
local function PaintToggle(Toggle, Allowed)
	local Template = Toggle:FindFirstAncestor("PermissionsMenu")
	Template = Template and Template.Inner.Templates:FindFirstChild("PlayerCardTemplate")
	if not Template then
		return
	end

	local Prefix = Allowed and "Revoke" or "Allow"

	local Gradient = Toggle:FindFirstChildOfClass("UIGradient")
	local From = Template:GetAttribute(Prefix .. "From")
	local To = Template:GetAttribute(Prefix .. "To")
	if Gradient and From and To then
		Gradient.Color = ColorSequence.new(From, To)
	end

	local Stroke = Toggle:FindFirstChildOfClass("UIStroke")
	local StrokeColour = Template:GetAttribute(Prefix .. "Stroke")
	if Stroke and StrokeColour then
		Stroke.Color = StrokeColour
	end

	local Label = Toggle:FindFirstChild("TextLabel")
	if Label then
		Label.Text = Allowed and "Revoke" or "Allow"
		local LabelStroke = Label:FindFirstChildOfClass("UIStroke")
		local LabelColour = Template:GetAttribute(Prefix .. "LabelStroke")
		if LabelStroke and LabelColour then
			LabelStroke.Color = LabelColour
		end
	end
end

local function PaintRow(Row, UserId)
	local Allowed = GrantedIds[UserId] == true
	local Decorates = DecorIds[UserId] == true
	local IsHere = Players:GetPlayerByUserId(UserId) ~= nil

	-- The id shows only until the name lookup lands, which is the same way the avatar behaves.
	Row.PlayerName.Text = NameFor(UserId) or ("User " .. UserId)

	if Allowed or Decorates then
		-- Said plainly, because a row for somebody who is not here is new and would otherwise read as
		-- a bug: the access is real and it is still theirs, they are just not in the server.
		local What = (Allowed and Decorates) and "Can help and decorate"
			or Allowed and "Can help"
			or "Can decorate"
		Row.State.Text = IsHere and (What .. " on your island") or (What .. " - not in the server")
	else
		Row.State.Text = "No access"
	end

	PaintToggle(Row.Toggle, Allowed)
	local DecorToggle = Row:FindFirstChild("DecorToggle")
	if DecorToggle then
		PaintToggle(DecorToggle, Decorates)
	end
end

local function BuildRow(UserId)
	local Row = Template:Clone()
	Row.Name = "Player" .. UserId
	Row.Visible = true
	Row.LayoutOrder = 0

	-- The avatar is fetched rather than composed by hand: GetUserThumbnailAsync yields and can fail on
	-- a fresh join, so it is spawned and the row draws without it until it arrives.
	task.spawn(function()
		local Ok, Image = pcall(function()
			return Players:GetUserThumbnailAsync(
				UserId,
				Enum.ThumbnailType.HeadShot,
				Enum.ThumbnailSize.Size100x100)
		end)

		if Ok and Image and Row.Parent then
			Row.Avatar.Image = Image
		end
	end)

	-- The name, for a standing grant whose holder is not in the server. Same treatment as the avatar:
	-- spawned, and the row repainted when it arrives rather than held blank waiting for it.
	if Names[UserId] == nil and not Players:GetPlayerByUserId(UserId) then
		task.spawn(function()
			local Ok, Name = pcall(function()
				return Players:GetNameFromUserIdAsync(UserId)
			end)

			if Ok and Name then
				Names[UserId] = Name
				if Row.Parent then
					PaintRow(Row, UserId)
				end
			end
		end)
	end

	-- By name, not a recursive search: the row holds two toggles since v3.9.486.
	local function Wire(Toggle, Ids, Kind)
		local Detect = Toggle and Toggle:FindFirstChild("ActualButton")
		if not Detect then
			return
		end
		MenuController.Buttonize(Detect, Toggle, HoverScale, ButtonOptions)
		Detect.Activated:Connect(function()
			pcall(UiSfx.PlayClick)
			-- Read at press time, not captured: the state can change while the menu is open.
			local Allowed = Ids[UserId] == true
			if SetRemote then
				SetRemote:FireServer(UserId, not Allowed, Kind)
			end
		end)
	end
	Wire(Row:FindFirstChild("Toggle"), GrantedIds, nil)
	Wire(Row:FindFirstChild("DecorToggle"), DecorIds, "Decorate")

	Row.Parent = Hold
	return Row
end

local function Refresh()
	if not Menu or not Hold or not Template then
		return
	end

	-- EVERYONE IN THE SERVER, PLUS EVERYONE ALREADY GRANTED. The second half is the whole reason a
	-- saved grant stays revokable - without it, a friend who logs off takes their row with them and
	-- the only way to withdraw their access would be to wait for them to come back.
	local Wanted = {}

	for _, Player in ipairs(Players:GetPlayers()) do
		-- Nobody grants themselves access to their own island.
		if Player ~= LocalPlayer then
			Wanted[Player.UserId] = true
		end
	end

	for UserId in pairs(GrantedIds) do
		if UserId ~= LocalPlayer.UserId then
			Wanted[UserId] = true
		end
	end
	for UserId in pairs(DecorIds) do
		if UserId ~= LocalPlayer.UserId then
			Wanted[UserId] = true
		end
	end

	for UserId in pairs(Wanted) do
		local Row = Rows[UserId]
		if not Row or not Row.Parent then
			Row = BuildRow(UserId)
			Rows[UserId] = Row
		end

		PaintRow(Row, UserId)
	end

	-- Anyone who has left AND holds no standing grant.
	for UserId, Row in pairs(Rows) do
		if not Wanted[UserId] then
			if Row.Parent then
				Row:Destroy()
			end
			Rows[UserId] = nil
		end
	end
end

local function SetMenuOpen(IsOpen)
	if not Menu or Menu.Visible == IsOpen then
		return
	end

	Menu.Visible = IsOpen
	ApplyHudIcon()
	if IsOpen then
		Refresh()
		pcall(UiSfx.Play, "MenuPopUp")
	else
		pcall(UiSfx.Play, "MenuCancel")
	end
end

function IslandPermissionController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local GameUI = PlayerGui:WaitForChild("GameUI", 20)
	Menu = GameUI and GameUI:WaitForChild("PermissionsMenu", 20)
	if not Menu then
		warn("[IslandPermissionController] no PermissionsMenu")
		return
	end

	Hold = Menu.Inner.ScrollingFrame.Hold
	Template = Menu.Inner.Templates:FindFirstChild("PlayerCardTemplate")
	if not Template then
		warn("[IslandPermissionController] no PlayerCardTemplate")
		return
	end
	Template.Visible = false

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Permissions")
	SetRemote = Folder:WaitForChild("Set")

	Folder:WaitForChild("State").OnClientEvent:Connect(function(Granted, _Allowed, DecorGranted)
		-- nil means the push was aimed at the OTHER half - the list of islands this player may work,
		-- which the resource controller reads. Leaving the table alone rather than clearing it stops a
		-- message meant for that from wiping this menu.
		if type(Granted) ~= "table" then
			return
		end

		table.clear(GrantedIds)
		for _, UserId in ipairs(Granted) do
			GrantedIds[UserId] = true
		end
		-- The decoration list rides third (v3.9.486); always sent alongside the first.
		if type(DecorGranted) == "table" then
			table.clear(DecorIds)
			for _, UserId in ipairs(DecorGranted) do
				DecorIds[UserId] = true
			end
		end

		-- Only while it is open. A menu nobody is looking at does not need rebuilding, and Refresh
		-- fetches avatars.
		if Menu.Visible then
			Refresh()
		end
	end)

	-- ASKED FOR, not just waited on. The same hole the swing gate had: a push sent before this
	-- listener existed is gone, and the owner's own list would read blank until they changed
	-- something.
	local Request = Folder:FindFirstChild("Request")
	if Request then
		Request:FireServer()
	end

	-- The list changes as people come and go, but only redrawn while somebody is looking at it.
	Players.PlayerAdded:Connect(function()
		if Menu.Visible then
			Refresh()
		end
	end)
	Players.PlayerRemoving:Connect(function()
		if Menu.Visible then
			task.defer(Refresh)
		end
	end)

	local Close = Menu:FindFirstChild("Close")
	if Close and Close:IsA("GuiButton") then
		pcall(MenuController.Buttonize, Close, Close, HoverScale, ButtonOptions)
		Close.Activated:Connect(function()
			SetMenuOpen(false)
		end)
	end

	-- THE INVITE BUTTON under the list. The menu stays open behind Roblox's prompt, so somebody who
	-- invites a friend lands back on the list they will be granting access from.
	local Invite = Menu.Inner:FindFirstChild("InviteButton")
	local InviteDetect = Invite and Invite:FindFirstChild("ActualButton")
	if InviteDetect then
		MenuController.Buttonize(InviteDetect, Invite, HoverScale, ButtonOptions)
		InviteDetect.Activated:Connect(function()
			pcall(UiSfx.PlayClick)
			PromptInvite()
		end)
	end

	-- Re-runnable, because RivetUI has ResetOnSpawn = true: the bar is destroyed and copied fresh on
	-- every respawn, so a button captured once becomes a corpse that still hovers and does nothing.
	local function BindBarButton()
		local RivetUI = PlayerGui:FindFirstChild("RivetUI")
		local GameBars = RivetUI and RivetUI:FindFirstChild("GameBars")
		local Bar = GameBars and GameBars:FindFirstChild("SettingsBar")
		local Button = Bar and Bar:FindFirstChild("Invite")
		local Detect = Button and Button:FindFirstChild("ActualButton")
		if not Detect then
			return false
		end

		MenuController.Buttonize(Detect, Button, HoverScale, ButtonOptions)
		Detect.MouseButton1Click:Connect(function()
			pcall(UiSfx.PlayClick)
			SetMenuOpen(not Menu.Visible)
		end)

		-- The icon belongs to the NEW button after a respawn, so it is re-found and repainted rather
		-- than left pointing at the destroyed one.
		HudIcon = Button:FindFirstChild("Icon")
		ApplyHudIcon()

		-- WATCHED ON THE PROPERTY, not just painted inside SetMenuOpen.
		--
		-- MenuExclusivity closes a menu by writing Visible directly, and ThankYouController does the same
		-- when it suppresses one behind its popup. Neither goes through SetMenuOpen, so an icon painted
		-- only there kept the pressed variant after the menu had already gone.
		--
		-- Guarded, because this re-runs on every respawn.
		if not VisibleWatched then
			VisibleWatched = true
			Menu:GetPropertyChangedSignal("Visible"):Connect(ApplyHudIcon)
		end

		return true
	end

	PlayerGui:WaitForChild("RivetUI", 20)
	BindBarButton()

	PlayerGui.ChildAdded:Connect(function(Child)
		if Child.Name ~= "RivetUI" then
			return
		end

		task.defer(function()
			for _ = 1, 50 do
				if BindBarButton() then
					return
				end
				task.wait(0.1)
			end

			warn("[IslandPermissionController] the bar button never came back after a respawn")
		end)
	end)
end

return IslandPermissionController
