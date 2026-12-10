-- PlotSignController.luau
--
-- The gamepass signs standing on the island tiles. Each one is a card from the Exclusive Shop planted
-- in the world: the same icon, the same title, the same description, a Purchase button that prompts
-- the same pass, and the same grey OWNED button once it is bought.
--
-- THE ART IS COPIED FROM THE SHOP CARD, never authored twice. Both are matched by the PassName
-- attribute they each carry, so the sign shows whatever the card currently says - reword a
-- description in Studio and the sign changes with it, with nothing here to update.
--
-- PAINTED FOR WHOEVER IS LOOKING, not for whoever owns the island. Every sign the client can see is
-- bound, including the ones on other players' islands, and each is greyed according to what the
-- LOCAL player owns. That is the only reading that makes sense for a buy button: pressing it prompts
-- YOU, so it must say whether YOU already have it. It also means a visitor sees a finished sign
-- rather than the placeholder the template ships with - all of this paints locally, so nobody else's
-- island is changed by being looked at.
--
-- API:
--   PlotSignController.Start()

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlotSignConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("PlotSignConfig"))
local UiSfx = require(Shared:WaitForChild("UiSfx"))

local ClientRoot = script.Parent.Parent.Parent
local PurchaseController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("Commerce"):WaitForChild("PurchaseController"))
local ButtonSparkle = require(ClientRoot:WaitForChild("GAME"):WaitForChild("UI"):WaitForChild("ButtonSparkle"))

local PlotSignController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

-- The shop menu the art is copied from. Resolved on its own thread, because a sign must still prompt
-- and grey correctly if the menu never turns up - it would just keep the art it was authored with.
local ShopMenu = nil

-- Sign -> what was found on it, and what it looked like BEFORE anything here painted it.
local Bound = {}

-- Signs with a Bind already in flight. Bind can sit inside WaitForGui for ten seconds, and the repair
-- sweep runs every five - without this it would stack a second wait on top of one still running, and
-- then a third, for as long as a board's face stayed missing.
local Binding = {}

-- Pass -> its card in the shop, so the menu is not walked once per sign per repaint.
local Cards = {}

-- One warning per pass, not one per repaint: a missing card is a thing to fix once, not a stream.
local CardWarned = {}

-- The corrected owned list, see the re-ask in Start.
local OwnedOverride = nil

-- The shop's grow, copied rather than shared - see WireHover.
local HoverTween = TweenInfo.new(0.1, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

local function OwnsPass(PassName)
	if OwnedOverride and OwnedOverride[PassName] ~= nil then
		return OwnedOverride[PassName] == true
	end

	local Owned = false
	pcall(function()
		Owned = PurchaseController.OwnsPass(PassName) == true
	end)
	return Owned
end

-- The shop card selling this pass, found by the attribute rather than by frame name: the cards are
-- called Gamepass_Slot1..6, so a name match would break the moment two of them are swapped in the
-- layout - which is exactly the mistake the attribute was introduced to prevent.
local function CardFor(PassName)
	local Cached = Cards[PassName]
	if Cached and Cached.Parent then
		return Cached
	end

	if not ShopMenu then
		return nil
	end

	for _, Descendant in ipairs(ShopMenu:GetDescendants()) do
		if Descendant:IsA("GuiObject")
			and Descendant:GetAttribute(PlotSignConfig.PassAttribute) == PassName then

			Cards[PassName] = Descendant
			return Descendant
		end
	end

	return nil
end

-- Title, description and icon, carried across from the card.
--
-- Each of the three is copied only if BOTH sides are there and are the class expected. A sign missing
-- its Info label should still get its title and its icon, rather than the whole copy failing on the
-- one piece that is absent.
local function CopyCardContent(Gui, PassName)
	if not ShopMenu then
		-- Not a failure yet - the menu is still resolving, and RefreshAll comes back once it has.
		return
	end

	local Card = CardFor(PassName)
	if not Card then
		if not CardWarned[PassName] then
			CardWarned[PassName] = true
			warn(string.format(
				"[PlotSignController] no shop card carries PassName %q - that sign keeps its authored art",
				PassName))
		end
		return
	end

	local Title = Gui:FindFirstChild(PlotSignConfig.TitleName, true)
	local CardTitle = Card:FindFirstChild(PlotSignConfig.CardTitleName)
	if Title and Title:IsA("TextLabel") and CardTitle and CardTitle:IsA("TextLabel") then
		Title.Text = CardTitle.Text
	end

	local Info = Gui:FindFirstChild(PlotSignConfig.InfoName, true)
	local CardSubtitle = Card:FindFirstChild(PlotSignConfig.CardSubtitleName)
	if Info and Info:IsA("TextLabel") and CardSubtitle and CardSubtitle:IsA("TextLabel") then
		Info.Text = CardSubtitle.Text
	end

	local Icon = Gui:FindFirstChild(PlotSignConfig.IconName, true)
	local CardIcon = Card:FindFirstChild(PlotSignConfig.CardIconName)
	if Icon and Icon:IsA("ImageLabel") and CardIcon and CardIcon:IsA("ImageLabel")
		and CardIcon.Image ~= "" then

		Icon.Image = CardIcon.Image
	end
end

-- WHERE ON THE BOARD IS THE CURSOR?
--
-- The mouse ray hits the sign's PART; this turns that world point into a point on the SurfaceGui's
-- canvas, so the button's own rectangle can be tested against it.
--
-- MEASURED, not assumed. With the cursor over the button, MouseMoved reported canvas (248,123) while
-- the same instant's Mouse.Hit sat at part-local (-0.025, -1.098, 2.212) on a 2.75 x 5.5 face:
--
--   u = 0.5 + z/SizeZ  ->  0.5 + 2.212/5.5 = 0.902   against 248/275 = 0.902
--   v = 0.5 - y/SizeY  ->  0.5 + 1.098/2.75 = 0.899   against 123/137.5 = 0.895
--
-- ONLY THE LEFT FACE IS MEASURED, which is the one all three signs use. Any other face returns nil
-- and the guard below simply stands down - the button still works, it just flickers as it did before.
-- Extending this means measuring that face the same way rather than guessing its axes.
local function CanvasPointUnderCursor(Entry)
	if Entry.Gui.Face ~= Enum.NormalId.Left then
		return nil
	end

	local Part = Entry.Gui.Parent
	if not Part or not Part:IsA("BasePart") then
		return nil
	end

	local Mouse = LocalPlayer:GetMouse()
	if not Mouse or Mouse.Target ~= Part then
		-- The cursor is not on this board at all, so there is nothing to work out.
		return nil
	end

	local Local = Part.CFrame:PointToObjectSpace(Mouse.Hit.Position)
	local Canvas = Entry.Gui.AbsoluteSize
	return Vector2.new(
		(0.5 + Local.Z / Part.Size.Z) * Canvas.X,
		(0.5 - Local.Y / Part.Size.Y) * Canvas.Y
	)
end

-- Is the cursor genuinely still on the button, or did its own growth move the edges out from under a
-- pointer that has not gone anywhere?
local function IsCursorOnButton(Entry)
	local Point = CanvasPointUnderCursor(Entry)
	if not Point then
		return false
	end

	local Position = Entry.Button.AbsolutePosition
	local Size = Entry.Button.AbsoluteSize
	if Size.X < 1 or Size.Y < 1 then
		return false
	end

	return Point.X >= Position.X and Point.X <= Position.X + Size.X
		and Point.Y >= Position.Y and Point.Y <= Position.Y + Size.Y
end

-- HOVER GROW, wired here rather than through MenuButtonize.Buttonize.
--
-- The RIVET helper is what every menu button uses and was tried first. The reason it is not used is
-- ONE LINE of it: IsCursorInside, the guard that decides whether a MouseLeave is real.
--
-- That guard exists because growing an element under the cursor moves its edges, and Roblox answers
-- by firing MouseLeave even though the pointer has not moved - so a leave is checked against the
-- element's bounds rather than believed. It does that check with GetMouseLocation against
-- AbsolutePosition. On a SCREEN gui both are screen pixels and it works. On a SURFACE gui they are
-- different spaces: this button's AbsolutePosition rect is x 151..261 on a 275-wide CANVAS, while the
-- mouse location is a point on a 1920-wide SCREEN. The comparison cannot come out true, so on a world
-- panel every leave - spurious or not - is taken at face value.
--
-- NOT PATCHED FROM HERE. It is RIVET, and a screen-menu helper not covering world panels is a
-- framework question rather than something to fix from inside a game controller. Worth saying plainly
-- that Buttonize was never seen working cleanly here either: every run of it happened to be made with
-- a full-screen menu open over the sign, eating the input, so it is the GUARD that is known to be
-- wrong on a SurfaceGui, not the whole helper.
--
-- So this plays the tween Buttonize would have played - 0.1s, Back/Out, the shop's 1.06 - with the
-- same guard written against the canvas instead of the screen. MEASURED with the menus shut: 1.000 ->
-- 1.065 -> settles 1.060, HELD for 4.3s parked on the button, then 0.995 -> 1.000 on the way out. No
-- chatter.
--
-- No hover SOUND, unlike Buttonize: a menu button pings because a menu is a focused, deliberate place,
-- and a sign standing in the world would ping every time a cursor grazed it on the way past.
local function WireHover(Entry)
	local Scale = Entry.Scale
	if not Scale then
		return
	end

	-- Read once, before anything here has touched it - for the same reason the button's authored
	-- colour is. A rest value re-read later is whatever the last grow left behind.
	local Rest = Scale.Scale
	local Grown = Rest * (tonumber(PlotSignConfig.HoverScale) or 1.06)

	Entry.Button.MouseEnter:Connect(function()
		if Entry.Hovering then
			return
		end

		Entry.Hovering = true
		TweenService:Create(Scale, HoverTween, { Scale = Grown }):Play()
	end)

	Entry.Shrink = function()
		if not Entry.Hovering then
			return
		end

		Entry.Hovering = false
		TweenService:Create(Scale, HoverTween, { Scale = Rest }):Play()
	end

	Entry.Button.MouseLeave:Connect(function()
		if not Entry.Hovering then
			return
		end

		-- IGNORED IF THE CURSOR IS STILL ON THE BUTTON. This is the whole fix: checked against the
		-- button's own bounds rather than trusted, because the event cannot tell a real exit from the
		-- geometry having moved.
		--
		-- ONCE THIS IS IGNORED, NO SECOND LEAVE IS COMING. Roblox already believes the cursor is
		-- outside, so the real exit raises nothing and the button would sit grown for good. That is
		-- what the sweep in Start is for: with a working inside-test available, LEAVING is decided
		-- there rather than here, and this event is only the fast path for a face the test cannot
		-- read.
		if Entry.CanTest and IsCursorOnButton(Entry) then
			return
		end

		Entry.Shrink()
	end)
end

-- Greys the button, or puts it back.
--
-- The authored green is RESTORED from what was captured at bind time, never re-read here: reading the
-- gradient back after this has greyed it would read our own grey and treat that as the authored
-- colour, and the button could then never go green again.
local function Paint(Sign)
	local Entry = Bound[Sign]
	if not Entry then
		return
	end

	local Owned = OwnsPass(Entry.Pass)

	-- Written onto the sign for the same reason the shop writes it onto a card: the click reads it at
	-- press time, so a pass bought this session stops prompting without anything being rebuilt.
	Sign:SetAttribute("Owned", Owned)

	if Entry.Label then
		Entry.Label.Text = Owned and PlotSignConfig.OwnedText or Entry.AuthoredText
	end

	if Entry.Gradient then
		if Owned then
			Entry.Gradient.Color = ColorSequence.new(
				PlotSignConfig.OwnedGradientTop, PlotSignConfig.OwnedGradientBottom)
		elseif Entry.AuthoredColor then
			Entry.Gradient.Color = Entry.AuthoredColor
		end
	end
end

local function PaintAll()
	for Sign in pairs(Bound) do
		if Sign.Parent then
			Paint(Sign)
		end
	end
end

-- Re-copies the art as well as repainting. Runs once the shop menu has resolved, which is normally
-- after the first signs have already been bound.
local function RefreshAll()
	for Sign, Entry in pairs(Bound) do
		if Sign.Parent then
			CopyCardContent(Entry.Gui, Entry.Pass)
			Paint(Sign)
		end
	end
end

-- Waits for the sign's SurfaceGui rather than looking once.
--
-- The tag announces the MODEL, and under streaming a tile arrives in pieces - the first look can land
-- before the board's face is there. Bounded, and gives up if the sign goes away while waiting.
local function WaitForGui(Sign)
	local Gui = Sign:FindFirstChildWhichIsA("SurfaceGui", true)
	if Gui then
		return Gui
	end

	local Deadline = os.clock() + (tonumber(PlotSignConfig.GuiWaitSeconds) or 10)
	while os.clock() < Deadline do
		task.wait(0.2)
		if not Sign.Parent then
			return nil
		end

		Gui = Sign:FindFirstChildWhichIsA("SurfaceGui", true)
		if Gui then
			return Gui
		end
	end

	return nil
end

local function Bind(Sign)
	if Bound[Sign] then
		return
	end

	-- The authored TEMPLATES carry the tag too, since that is how every clone inherits it. They are
	-- not signs anyone can press, and painting one would write OWNED into the template the client
	-- holds a copy of.
	if Sign:IsDescendantOf(ReplicatedStorage) then
		return
	end

	local PassName = Sign:GetAttribute(PlotSignConfig.PassAttribute)
	if type(PassName) ~= "string" or PassName == "" then
		warn(string.format("[PlotSignController] %s is tagged but has no %s attribute",
			Sign:GetFullName(), PlotSignConfig.PassAttribute))
		return
	end

	local Gui = WaitForGui(Sign)
	if not Gui then
		return
	end

	-- Between the wait above and here, the same sign may have been bound by another pass.
	if Bound[Sign] then
		return
	end

	-- WAITED FOR, like the SurfaceGui above and the UIScale below (v3.9.249). All four signs in the live
	-- error report - PirateBoat, GalaxyTools, FasterWorker, DoubleProcessor - DO have Buy.ActualButton in
	-- their templates (checked), so "has no Buy.ActualButton" was the same piecewise-replication race: the
	-- Gui arrived, the button had not, and this warned (~200 times live) and left it to Repair. Now it waits
	-- out the same GuiWaitSeconds and only warns if the button genuinely never comes. Bind already runs
	-- on its own thread under TryBind, so the wait blocks nothing.
	local Buy, Button
	local Deadline = os.clock() + (tonumber(PlotSignConfig.GuiWaitSeconds) or 10)
	repeat
		Buy = Gui:FindFirstChild(PlotSignConfig.BuyFrameName, true)
		Button = Buy and Buy:FindFirstChild(PlotSignConfig.BuyButtonName, true)
		if Button and Button:IsA("GuiButton") then
			break
		end
		task.wait(0.25)
	until os.clock() >= Deadline or not Sign.Parent or Bound[Sign]
	if Bound[Sign] or not Sign.Parent then
		return
	end
	if not Button or not Button:IsA("GuiButton") then
		warn(string.format("[PlotSignController] %s has no %s.%s to press",
			Sign:GetFullName(), PlotSignConfig.BuyFrameName, PlotSignConfig.BuyButtonName))
		return
	end

	local Gradient = Buy:FindFirstChildOfClass("UIGradient")
	local Label = Buy:FindFirstChild(PlotSignConfig.BuyLabelName)

	Bound[Sign] = {
		Pass = PassName,
		Gui = Gui,
		Button = Button,
		Scale = Buy:FindFirstChildOfClass("UIScale"),
		Hovering = false,

		-- Whether the cursor's position on this board can actually be worked out - see
		-- CanvasPointUnderCursor. False falls back to trusting MouseLeave, which flickers.
		CanTest = Gui.Face == Enum.NormalId.Left,
		Gradient = Gradient,
		Label = (Label and Label:IsA("TextLabel")) and Label or nil,

		-- Captured BEFORE the first paint, which is the only moment either is still what Marc
		-- authored.
		AuthoredColor = Gradient and Gradient.Color or nil,
		AuthoredText = (Label and Label:IsA("TextLabel")) and Label.Text or "",
	}

	CopyCardContent(Gui, PassName)

	-- A UISCALE CAN SIMPLY BE LATE, AND NIL WAS PERMANENT. The sign is cloned into Workspace on the
	-- server and replicates piecewise - which WaitForGui above already allows for, waiting up to ten
	-- seconds for the SurfaceGui itself. Buy can just as easily arrive carrying its ActualButton while
	-- the UIScale is still in flight.
	--
	-- WireHover RETURNS IMMEDIATELY ON A NIL SCALE, so before this the button never grew again for the
	-- rest of the session even once the UIScale landed, and the only trace was a warning that reads as
	-- a missing asset rather than a race. All four sign templates under Assets.GAME.Plot were checked
	-- and every one has Buy.UIScale, which is what makes a race the likelier reading of the ten logged
	-- against FasterWorkerSign.
	--
	-- WATCHED rather than waited for, so a sign that genuinely has no UIScale still binds its CLICK
	-- handler at once instead of sitting dead for the length of a timeout. The warning moved inside the
	-- timeout for the same reason: a UIScale that is merely late is not worth reporting.
	if not Bound[Sign].Scale then
		task.spawn(function()
			local Deadline = os.clock() + (tonumber(PlotSignConfig.GuiWaitSeconds) or 10)
			while os.clock() < Deadline do
				task.wait(0.2)
				if not Buy.Parent or not Bound[Sign] then
					return
				end

				local Late = Buy:FindFirstChildOfClass("UIScale")
				if Late then
					-- Safe to wire a second time: the call below connected nothing, having returned on
					-- the nil Scale before it reached any of the connections.
					Bound[Sign].Scale = Late
					WireHover(Bound[Sign])
					return
				end
			end

			warn(string.format("[PlotSignController] %s has no UIScale under %s - its button will not grow",
				Sign:GetFullName(), PlotSignConfig.BuyFrameName))
		end)
	end
	WireHover(Bound[Sign])

	Button.Activated:Connect(function()
		pcall(UiSfx.PlayClick)

		-- Read at press time rather than captured, so a pass bought a moment ago does not prompt
		-- again. Same reasoning as the shop's cards, and the same attribute.
		if Sign:GetAttribute("Owned") == true then
			return
		end

		-- STARS BEFORE THE PROMPT, not after. PromptPass can YIELD before it opens anything - the gift
		-- path invokes a RemoteFunction to confirm the target first - and a burst queued behind that
		-- would land whenever the server got round to answering rather than under the finger.
		--
		-- Only on a press that actually does something: sparkles over an OWNED button would celebrate
		-- a press that is deliberately ignored. That press still gets the click sound and the squash.
		pcall(ButtonSparkle.Burst, Buy, PlotSignConfig.SparkleCount, PlotSignConfig.SparkleScale)

		pcall(PurchaseController.PromptPass, PassName)
	end)

	Paint(Sign)
end

-- The only way Bind is ever called. Guards against binding the same sign twice at once, and keeps a
-- thrown error inside one sign rather than killing whichever loop was walking the list.
local function TryBind(Sign)
	if Bound[Sign] or Binding[Sign] then
		return
	end

	Binding[Sign] = true
	task.spawn(function()
		local Ok, Error = pcall(Bind, Sign)
		Binding[Sign] = nil
		if not Ok then
			warn("[PlotSignController] bind " .. Sign:GetFullName() .. ": " .. tostring(Error))
		end
	end)
end

-- THE REPAIR SWEEP (v3.9.62).
--
-- EVERY FAILURE PATH IN Bind GIVES UP FOR THE SESSION, and that is the bug Marc reported as signs that
-- "lack icons or just never sync". A SurfaceGui that has not arrived inside GuiWaitSeconds, a missing
-- Buy button, a card the shop menu did not hold yet: none of them retried, so a sign that lost one
-- race stayed on its authored placeholder until the player rejoined.
--
-- Two jobs, both idempotent: bind anything tagged that is not bound, and re-copy the art onto anything
-- bound that is still wearing the placeholder. Once every sign is bound and painted this walks a
-- four-entry tag list and does nothing.
local function Repair()
	for _, Sign in ipairs(CollectionService:GetTagged(PlotSignConfig.Tag)) do
		if Sign.Parent and not Sign:IsDescendantOf(ReplicatedStorage) then
			TryBind(Sign)
		end
	end

	for Sign, Entry in pairs(Bound) do
		if Sign.Parent then
			local Icon = Entry.Gui:FindFirstChild(PlotSignConfig.IconName, true)
			if Icon and Icon:IsA("ImageLabel")
				and (Icon.Image == "" or Icon.Image == PlotSignConfig.PlaceholderImage) then

				CopyCardContent(Entry.Gui, Entry.Pass)
			end
		end
	end
end

function PlotSignController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

		-- POLLED RATHER THAN TWO BOUNDED WaitForChild CALLS (v3.9.62). See ShopMenuWaitSeconds in the
		-- config for why the old twenty-second pair was the wrong shape: a timeout returned, RefreshAll
		-- never ran, and every sign kept its placeholder for the session.
		local Timeout = tonumber(PlotSignConfig.ShopMenuWaitSeconds) or 120
		local Deadline = os.clock() + Timeout
		while os.clock() < Deadline do
			local GameUI = PlayerGui:FindFirstChild("GameUI")
			ShopMenu = GameUI and GameUI:FindFirstChild(PlotSignConfig.ShopMenuName)
			if ShopMenu then
				break
			end
			task.wait(0.5)
		end

		if not ShopMenu then
			warn(string.format("[PlotSignController] no %s after %ds - the signs keep their authored art",
				PlotSignConfig.ShopMenuName, Timeout))
			return
		end

		RefreshAll()
	end)

	-- Each on its own thread: Bind waits for the board's face, and one slow sign must not hold up the
	-- rest of them.
	for _, Sign in ipairs(CollectionService:GetTagged(PlotSignConfig.Tag)) do
		TryBind(Sign)
	end

	-- Catches whatever the races above dropped. See Repair.
	task.spawn(function()
		while true do
			task.wait(tonumber(PlotSignConfig.RepairSeconds) or 5)
			local Ok, Error = pcall(Repair)
			if not Ok then
				warn("[PlotSignController] repair: " .. tostring(Error))
			end
		end
	end)

	-- LEAVING IS DECIDED HERE, not by MouseLeave - see the note on that connection.
	--
	-- Costs nothing when nothing is hovered: the loop runs over signs currently grown, which is at
	-- most one and almost always none, and does no work at all until a button has actually popped.
	RunService.Heartbeat:Connect(function()
		for _, Entry in pairs(Bound) do
			if Entry.Hovering and Entry.CanTest and not IsCursorOnButton(Entry) then
				Entry.Shrink()
			end
		end
	end)

	CollectionService:GetInstanceAddedSignal(PlotSignConfig.Tag):Connect(function(Sign)
		TryBind(Sign)
	end)

	CollectionService:GetInstanceRemovedSignal(PlotSignConfig.Tag):Connect(function(Sign)
		Bound[Sign] = nil
	end)

	-- REPAINT WHEN A PURCHASE LANDS, so the sign the player just pressed greys out in front of them
	-- rather than on their next join.
	pcall(function()
		PurchaseController.Updated:Connect(function(ProductName)
			-- Kept in step with the corrected list below, or the next repaint would overwrite a pass
			-- bought just now with the older answer.
			if OwnedOverride and type(ProductName) == "string" then
				OwnedOverride[ProductName] = true
			end

			task.spawn(PaintAll)
		end)
	end)

	-- RE-ASK FOR OWNERSHIP once the server has finished checking every pass.
	--
	-- PurchaseController fills its cache from ONE call made at startup, while the server is still
	-- working through UserOwnsGamePassAsync for each pass - so the answer is whatever had resolved by
	-- then, and a player who owns a pass can be shown a live Purchase button on the sign for it.
	--
	-- PassesLoaded is the player attribute the server sets after the last of those returns, and
	-- attributes replicate, so it is the one moment the answer is complete. The shop asks again at
	-- exactly this point for exactly this reason; each holds its own corrected list because
	-- PurchaseController's cache is not re-filled by either.
	task.spawn(function()
		if not LocalPlayer:GetAttribute("PassesLoaded") then
			-- A timeout rather than a bare wait: an attribute that never arrives must not leave every
			-- sign stuck offering a pass the player already owns.
			local Deadline = os.clock() + (tonumber(PlotSignConfig.PassesLoadedTimeout) or 30)
			while not LocalPlayer:GetAttribute("PassesLoaded") and os.clock() < Deadline do
				task.wait(0.25)
			end
		end

		local Communication = ReplicatedStorage:WaitForChild("Communication", 10)
		local GameFolder = Communication and Communication:FindFirstChild("GAME")
		local Folder = GameFolder and GameFolder:FindFirstChild("Purchases")
		local GetOwned = Folder and Folder:FindFirstChild("GetOwned")
		if not GetOwned or not GetOwned:IsA("RemoteFunction") then
			return
		end

		local Ok, Result = pcall(function()
			return GetOwned:InvokeServer()
		end)
		if Ok and type(Result) == "table" then
			OwnedOverride = Result
			PaintAll()
		end
	end)
end

return PlotSignController
