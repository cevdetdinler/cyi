-- OfflineEarningsController.luau
-- The "welcome back" panel: what your workers collected and what your processors are holding, shown
-- once on join.
--
-- THE UI ONLY. Nothing here decides what a player is owed or grants it - the server will own both, for
-- the obvious reason that a client deciding its own offline payout is a client that pays itself
-- whatever it likes. This renders what it is handed and reports which button was pressed.
--
-- API:
--   OfflineEarningsController.Start()
--   OfflineEarningsController.Show(Workers, Processors)   two lists of { Name, Amount }
--   OfflineEarningsController.Hide()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MarketplaceService = game:GetService("MarketplaceService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local OfflineEarningsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("OfflineEarningsConfig"))
local MarketInfo = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("MarketInfo"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))

-- script is Client.GAME.UX.OfflineEarningsController, so two hops up is Client.GAME and three is
-- Client itself, which is where the RIVET folder sits.
local ClientRoot = script.Parent.Parent.Parent
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local UiSfx = require(Shared:WaitForChild("UiSfx"))
local PurchaseController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("Commerce"):WaitForChild("PurchaseController"))

local OfflineEarningsController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local Menu = nil

-- Buttonize is NOT idempotent: calling it twice on the same button stacks two sets of hover and press
-- connections, and the scale ends up fighting itself. Same guard the shop uses.
-- WEAK KEYS (v3.9.144) - see the note in ExclusiveShopController. A "have I wired this" guard must not
-- outlive the button it is guarding, and RivetUI buttons are destroyed on every respawn.
local Buttonized = setmetatable({}, { __mode = "k" })
local HoverScale = 1.06
local ButtonOptions = { IconRotation = false }

-- Set by whoever calls Show, so the buttons report back rather than acting on their own.
local OnContinue = nil
local OnDouble = nil

-- The product the 2x button buys. Read from config rather than typed here, so the name the button
-- prompts and the name the receipt handler matches are the same string.
OfflineEarningsController.ProductName = OfflineEarningsConfig.DoubleProductName

local function SetMenuOpen(IsOpen)
	if not Menu then
		return
	end

	local WasOpen = Menu.Visible
	Menu.Visible = IsOpen

	if IsOpen == WasOpen then
		return
	end

	if IsOpen then
		pcall(UiSfx.Play, "MenuPopUp")
	else
		pcall(UiSfx.Play, "MenuCancel")
	end
end

local function FillSection(Section, Entries)
	local Hold = Section.ScrollingFrame.Hold
	local Template = Hold:FindFirstChild("CellTemplate")
	if not Template then
		return 0
	end

	-- Everything that is not the template goes, including the preview cells left in while the panel was
	-- being laid out.
	for _, Child in ipairs(Hold:GetChildren()) do
		if Child:IsA("GuiObject") and Child ~= Template then
			Child:Destroy()
		end
	end

	local Shown = 0
	for Index, Entry in ipairs(Entries or {}) do
		local Catalog = ItemCatalog.Items[Entry.Name]
		local Amount = math.floor(tonumber(Entry.Amount) or 0)

		-- Nothing collected is not worth a cell. An item with no catalog entry is skipped rather than
		-- drawn blank - a nameless grey square reads as a bug.
		if Amount > 0 and Catalog then
			local Cell = Template:Clone()
			Cell.Name = "Cell_" .. Entry.Name
			Cell.LayoutOrder = Index
			Cell.Visible = true

			local Icon = Cell:FindFirstChild("Icon")
			if Icon and Catalog.Image then
				Icon.Image = Catalog.Image
			end

			local Count = Cell:FindFirstChild("Count")
			if Count then
				-- Compacted, because an idle overnight can produce five figures and the cell is 120
				-- pixels wide. FormatCompactNumber is what every other amount in this game uses.
				local Ok, Text = pcall(ValueFormatUtils.FormatCompactNumber, Amount)
				Count.Text = (Ok and Text) and tostring(Text) or tostring(Amount)
			end

			Cell.Parent = Hold
			Shown += 1
		end
	end

	return Shown
end

-- The authored position of the "2X" label, captured before it is ever moved so hiding and re-showing
-- the price is symmetrical. Lazily, not at startup: the menu is restyled from time to time and
-- snapshotting at load would freeze whatever happened to be there that session.
local AuthoredLabelPosition = nil
local AuthoredLabelAnchor = nil

local function RefreshPrice()
	if not Menu then
		return
	end

	local Button = Menu.Inner.Footer:FindFirstChild("DoubleButton")
	local Price = Button and Button:FindFirstChild("Price")
	if not Price then
		return
	end

	local Label = Button:FindFirstChild("Label")
	if Label and AuthoredLabelPosition == nil then
		AuthoredLabelPosition = Label.Position
		AuthoredLabelAnchor = Label.AnchorPoint
	end

	-- JUST "2X", NO PRICE [v3.9.57, Marc's call].
	--
	-- The label is authored into the TOP 58% of the button with the price under it, so hiding the price
	-- alone would leave "2X" sitting high above an empty gap. Centring it matches CONTINUE beside it,
	-- which is anchored dead centre.
	--
	-- Nothing is concealed by this: Roblox's own purchase prompt states the cost and takes the
	-- confirmation. This only changes what the button advertises.
	if OfflineEarningsConfig.ShowDoublePrice == false then
		Price.Visible = false
		Price.Text = ""
		if Label then
			Label.AnchorPoint = Vector2.new(0.5, 0.5)
			Label.Position = UDim2.fromScale(0.5, 0.5)
		end
		return
	end

	Price.Visible = true
	if Label and AuthoredLabelPosition then
		Label.AnchorPoint = AuthoredLabelAnchor
		Label.Position = AuthoredLabelPosition
	end

	-- FROM ROBLOX, never typed in. Every other price in this game comes from FormatProductCost for the
	-- same reason: a number written into the UI drifts the moment the product is edited on the site.
	if not OfflineEarningsController.ProductName then
		Price.Text = ""
		return
	end

	local Ok, Text = pcall(PurchaseController.FormatProductCost, OfflineEarningsController.ProductName)
	Price.Text = (Ok and Text and Text ~= "Error") and tostring(Text) or ""
end

local function WireButtons()
	if not Menu then
		return
	end

	local Footer = Menu.Inner:FindFirstChild("Footer")
	if not Footer then
		return
	end

	for Name, Handler in pairs({
		ContinueButton = function()
			SetMenuOpen(false)
			if OnContinue then
				OnContinue()
			end
		end,
		DoubleButton = function()
			if OfflineEarningsController.ProductName then
				pcall(PurchaseController.PromptProduct, OfflineEarningsController.ProductName)
			end

			-- The panel STAYS OPEN through the prompt. Closing it here would leave someone who cancelled
			-- staring at the game with no idea what they just declined, and someone who bought with no
			-- confirmation that it worked.
		end,
	}) do
		local Button = Footer:FindFirstChild(Name)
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

	-- The X. It is a GuiButton in its own right, so it animates itself rather than a child - and
	-- Buttonize only gives it the FEEL, so the close still has to be connected separately or it looks
	-- alive and does nothing.
	local Close = Menu:FindFirstChild("Close")
	if Close and Close:IsA("GuiButton") and not Buttonized[Close] then
		Buttonized[Close] = true
		pcall(MenuController.Buttonize, Close, Close, HoverScale, ButtonOptions)
		Close.Activated:Connect(function()
			SetMenuOpen(false)
			if OnContinue then
				-- Closing IS continuing. Anything else would leave a player who pressed X unpaid, and
				-- the X is the first thing some people reach for.
				OnContinue()
			end
		end)
	end
end

-- Workers and Processors are lists of { Name = "Logs", Amount = 24 }.
--
-- Info carries what the panel says ABOUT the payout rather than the payout itself: how long they were
-- away, whether that was capped, and how many workers were set to something their island does not have.
-- That last one matters - offline, nobody sees two miners standing idle, so without a line about it a
-- player silently loses a share of their earnings to a setting they have forgotten.
function OfflineEarningsController.Show(Workers, Processors, Info)
	if not Menu then
		return false
	end

	Info = Info or {}

	-- The server has already granted everything by the time this fires, so Continue and the X only need
	-- to shut the panel - there is nothing left to claim.
	OnContinue = nil
	OnDouble = nil

	local Inner = Menu.Inner
	local ShownWorkers = FillSection(Inner.WorkersSection, Workers)
	local ShownProcessors = FillSection(Inner.ProcessorsSection, Processors)

	-- NOTHING TO SHOW, NO PANEL. A "welcome back" that says you earned nothing is worse than no panel
	-- at all - it is a popup whose only content is a disappointment.
	if ShownWorkers == 0 and ShownProcessors == 0 then
		return false
	end

	-- An empty half is hidden rather than left as a heading over a void, and the other half takes the
	-- space so the panel does not look broken.
	Inner.WorkersSection.Visible = ShownWorkers > 0
	Inner.ProcessorsSection.Visible = ShownProcessors > 0

	if ShownWorkers > 0 and ShownProcessors == 0 then
		Inner.WorkersSection.Size = UDim2.new(1, 0, 0.74, 0)
	elseif ShownProcessors > 0 and ShownWorkers == 0 then
		Inner.ProcessorsSection.Size = UDim2.new(1, 0, 0.74, 0)
		Inner.ProcessorsSection.Position = UDim2.new(0.5, 0, 0.04, 0)
	end

	RefreshPrice()

	-- THE 2X IS OFFERED ONCE (v3.9.476). After it lands the server sends the panel again with the doubled
	-- totals and Info.Doubled, and the button goes: left up, it invited a second purchase that paid nothing
	-- (OfflineEarningsService.GrantDouble). A fresh welcome-back panel puts it back.
	local DoubleButton = Inner.Footer:FindFirstChild("DoubleButton")
	if DoubleButton then
		DoubleButton.Visible = Info.Doubled ~= true
	end

	SetMenuOpen(true)
	return true
end

function OfflineEarningsController.Hide()
	SetMenuOpen(false)
end

function OfflineEarningsController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		Menu = GameUI and GameUI:WaitForChild("OfflineEarningsMenu", 20)
		if not Menu then
			warn("[OfflineEarningsController] no OfflineEarningsMenu")
			return
		end

		-- SHUT ON START, whatever it was left as in Studio. The panel is authored visible so it can be
		-- edited, and without this every player would join to a popup full of preview cells.
		Menu.Visible = false

		WireButtons()
		task.spawn(RefreshPrice)

		-- THE SERVER DECIDES WHEN THIS APPEARS. It works out what was earned, grants it, and only then
		-- fires - so the panel is a receipt for something already banked rather than a promise.
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Folder = Communication:WaitForChild("GAME"):WaitForChild("OfflineEarnings")

		Folder:WaitForChild("Show").OnClientEvent:Connect(function(Workers, Processors, Info)
			OfflineEarningsController.Show(Workers, Processors, Info)
		end)

		-- GONE THE MOMENT ROBLOX SAYS IT WAS BOUGHT (v3.9.476), before the server's confirmation arrives, so
		-- a fast second press cannot open a second prompt in the gap.
		local DoubleId = MarketInfo.Products and MarketInfo.Products[OfflineEarningsController.ProductName]
		MarketplaceService.PromptProductPurchaseFinished:Connect(function(UserId, ProductId, IsPurchased)
			if IsPurchased and UserId == LocalPlayer.UserId and DoubleId and ProductId == DoubleId and Menu then
				local DoubleButton = Menu.Inner.Footer:FindFirstChild("DoubleButton")
				if DoubleButton then
					DoubleButton.Visible = false
				end
			end
		end)

		-- TOLD THE SERVER ONLY NOW, with the listener above already connected.
		--
		-- The payout is worked out and granted the moment the player joins, long before this file has
		-- finished waiting on PlayerGui and the menu. Firing the panel at that point would have nobody
		-- listening and Roblox would drop it in silence - which is exactly how the earnings arrived with
		-- no screen to show for them. The server parks the result until this is sent.
		Folder:WaitForChild("Ready"):FireServer()
	end)
end

return OfflineEarningsController
