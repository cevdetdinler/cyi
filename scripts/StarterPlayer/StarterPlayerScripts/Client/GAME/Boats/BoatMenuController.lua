-- BoatMenuController.luau
-- The boat catalogue at the dock, and the preview you buy or spawn from.
--
-- THE UI IS TIMBER 2'S, COPIED ACROSS BY HAND. Marc dragged StarterGui.Main.Menus.BoatMenu and
-- StarterGui.ChooseBoat out of the Timber 2 place, so this module is a port of Timber 2's
-- BoatMenuClient onto RIVET's plumbing rather than a UI of my own. Field names below are THEIRS - do
-- not tidy them, they have to match instances nobody here authored.
--
-- TWO STAGES, BOTH FRAMES IN GameUI. Timber 2 makes its preview a separate ScreenGui; Marc authored
-- ChooseBoat as a plain Frame instead, and flattened it - no Main wrapper. That is why the HUD blackout
-- here hides RivetUI rather than GameUI: GameUI is where the preview panel itself lives, so disabling
-- it would take the preview with it.
-- Picking a card puts a REAL hull on the water and swings the camera onto it - a boat is a thing you
-- look at rather than a row in a list.
--
-- ONE BUTTON DOES BUY AND SPAWN, and it flips the moment a purchase lands: the panel is BOUND to
-- BoatsOwned rather than re-read on a timer, so it becomes Spawn under the player's cursor with the
-- boat still on screen in front of them.
--
-- IF ChooseBoat IS MISSING the module does not break - each card's own button becomes the buy/spawn
-- button and the preview stage is skipped. That is the fallback, not the design.
--
-- UI CONTRACT
--   GameUI.BoatMenu { Header, Close (ImageButton), Inner.ScrollingFrame.Hold { UIListLayout, Example } }
--   Example.Inner { Title, Icon, Speed.Header, Seats.Header, Price (+ ImageLabel), Button
--                   { ActualButton, TextLabel }, ActualButton, UIGradient, UIStroke }
--   GameUI.ChooseBoat { Title, Spawn { ActualButton, TextLabel }, Close (ImageButton) }
--
-- API:
--   BoatMenuController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local LocalizationService = game:GetService("LocalizationService")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local BoatConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BoatConfig"))
local DevModeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("DevModeConfig"))
local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local Notify = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("Notify"))

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

local BoatMenuController = {}

local IsStarted = false
local Remotes = nil
local GameUI, Menu, Hold, Template = nil, nil, nil, nil
local ChooseBoat, ChooseMain = nil, nil
local PlayerDataClient, PurchaseController = nil, nil

local CurrentDock = nil
local Viewing = nil
local PreviewModel = nil
local SavedCameraType = nil
local SavedCameraCFrame = nil
local Cards = {}
local CountryCode = nil

local PreviewName = "_BoatPreviewModel"

local function Commas(Number)
	local Text = tostring(math.floor(tonumber(Number) or 0))
	local Result = Text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (Result:gsub("^,", ""))
end

local function GetOwned()
	if not PlayerDataClient then
		return {}
	end
	-- RIVET never calls Profile:Reconcile, so a key added to the template after a profile was saved
	-- reads nil forever. Every read of BoatsOwned defaults.
	local Ok, Owned = pcall(function()
		return PlayerDataClient.Get("BoatsOwned")
	end)
	return (Ok and type(Owned) == "table") and Owned or {}
end

local function GetCash()
	if not PlayerDataClient then
		return 0
	end
	local Ok, Wallet = pcall(function()
		return PlayerDataClient.Get("Wallet")
	end)
	return (Ok and type(Wallet) == "table" and tonumber(Wallet.Cash)) or 0
end

-- A price is either a number of Cash, the NAME of a product in MarketInfo, or the name of a PASS.
--
-- FormatProductCost answers for both products and passes: PurchaseController loads them into the same
-- ProductCosts table, so a pass name resolves exactly like a product name and this needs no second
-- lookup of its own.
local function IsPassBoat(Entry)
	return Entry ~= nil and Entry.Currency == "Pass"
end

local function PassName(Entry)
	return Entry and (Entry.PassName or Entry.Price) or nil
end

local function OwnsBoatPass(Entry)
	if not IsPassBoat(Entry) then
		return false
	end

	local Owned = false
	pcall(function()
		Owned = PurchaseController.OwnsPass(PassName(Entry)) == true
	end)
	return Owned
end
-- A price is either a number of Cash, the NAME of a product in MarketInfo, or the name of a PASS.
-- FormatProductCost yields
-- until Roblox has told us what it costs, and returns a string that already carries the Robux glyph.
-- "Coming Soon" IS THE HONEST ANSWER, not a swallowed error. FormatProductCost returns the literal
-- string "Error" for a product Roblox has never heard of, which is exactly the state a boat is in
-- before its dev product exists on the dashboard - the pirate ship is there today. Showing players the
-- word Error for something that simply is not on sale yet reads as a broken game.
local function RobuxText(ProductName)
	if not PurchaseController then
		return "Coming Soon"
	end
	local Ok, Formatted = pcall(PurchaseController.FormatProductCost, ProductName)
	if not Ok or Formatted == nil or Formatted == "" or Formatted == "Error" then
		return "Coming Soon"
	end
	return tostring(Formatted)
end

local function IsPurchasable(Entry)
	if Entry.Currency ~= "Robux" then
		return true
	end
	return RobuxText(Entry.Price) ~= "Coming Soon"
end

-- A cash boat's price as this player is quoted it, which is only ever different under /dev.
--
-- USED ON THE CASH PATHS ONLY. A Robux boat carries a product NAME in Entry.Price and is bought
-- through PurchaseController, never through this file's cash check - and a real-money price is not
-- something a chat command gets to move.
local function CashPrice(Entry)
	return DevModeConfig.Price(LocalPlayer, Entry.Price)
end

local function ClearPreviewModel()
	if PreviewModel then
		PreviewModel:Destroy()
		PreviewModel = nil
	end
	local Stray = workspace:FindFirstChild(PreviewName)
	if Stray then
		Stray:Destroy()
	end
end

local function RestoreCamera()
	if SavedCameraType then
		Camera.CameraType = SavedCameraType
		SavedCameraType = nil
	end
	if SavedCameraCFrame then
		Camera.CFrame = SavedCameraCFrame
		SavedCameraCFrame = nil
	end
end

-- RivetUI, not GameUI: the wallet bar and hotbar are the HUD worth clearing out of a preview shot, and
-- GameUI has to stay up because both boat panels live in it.
local function ShowHud(Visible)
	local Rivet = LocalPlayer:FindFirstChild("PlayerGui")
	Rivet = Rivet and Rivet:FindFirstChild("RivetUI")
	if Rivet then
		Rivet.Enabled = Visible
	end
end

-- THE PREVIEW HULL IS SCENERY. Anchored, non-collidable and stripped of anything that would advertise
-- itself, because it exists for the length of one camera move and a live hull would drift off or shove
-- the player into the sea.
local function SpawnPreviewHull(BoatName)
	local SpawnPos = CurrentDock and CurrentDock:FindFirstChild("SpawnPos", true)
	local Source = ReplicatedStorage.Assets.GAME:FindFirstChild(BoatConfig.AssetFolderName)
	local Asset = Source and Source:FindFirstChild(BoatName)
	if not (SpawnPos and Asset) then
		return nil
	end

	local Model = Asset:Clone()
	Model.Name = PreviewName
	for _, D in ipairs(Model:GetDescendants()) do
		if D:IsA("BillboardGui") or D:IsA("ProximityPrompt") or D:IsA("ParticleEmitter") then
			D:Destroy()
		elseif D:IsA("BasePart") then
			D.Anchored = true
			D.CanCollide = false
			D.CanQuery = false
		end
	end
	Model.Parent = workspace

	-- Timber 2's exact offset: the hull is nudged forward and to starboard of the spawn point so it
	-- sits in frame rather than centred on the camera's aim point.
	local BaseCF = SpawnPos:IsA("Attachment") and SpawnPos.WorldCFrame or SpawnPos.CFrame
	-- Same correction the server makes when it spawns the real thing: SpawnPos is authored on deck so
	-- that it survives the plot transform, which leaves it above the water.
	BaseCF = CFrame.new(BaseCF.Position.X, BoatConfig.GetSeaLevelY(), BaseCF.Position.Z)
		* (BaseCF - BaseCF.Position)
	local Size = Model:GetExtentsSize()
	Model:PivotTo(BaseCF + BaseCF.LookVector * Size.Z / 2 + BaseCF.RightVector * Size.X / 2)

	PreviewModel = Model
	return Model
end

local function CloseChooseBoat(ReopenMenu)
	Viewing = nil
	if ChooseBoat then
		ChooseBoat.Visible = false
	end
	ClearPreviewModel()
	RestoreCamera()
	ShowHud(true)
	if ReopenMenu and Menu then
		Menu.Visible = true
	end
end

local function CloseAll()
	Viewing = nil
	if ChooseBoat then
		ChooseBoat.Visible = false
	end
	ClearPreviewModel()
	RestoreCamera()
	ShowHud(true)
	if Menu then
		Menu.Visible = false
	end
	CurrentDock = nil
end

-- The one button that is both Buy and Spawn.
local function RefreshChooseButton()
	if not (ChooseMain and Viewing) then
		return
	end
	local Entry = BoatConfig.Get(Viewing)
	if not Entry then
		return
	end

	local Title = ChooseMain:FindFirstChild("Title")
	if Title and Title:IsA("TextLabel") then
		Title.Text = Entry.DisplayName or Viewing
	end

	local Spawn = ChooseMain:FindFirstChild("Spawn")
	local Label = Spawn and Spawn:FindFirstChild("TextLabel")
	if not Label then
		return
	end

	if GetOwned()[Viewing] then
		Label.Text = "Spawn!"
		MenuController.ButtonColor(Spawn, 1)
		return
	end

	-- A PASS BOAT reads its price from Passes rather than Products, but the same formatter answers for
	-- both - PurchaseController loads them into one table.
	if IsPassBoat(Entry) then
		local Cost = RobuxText(PassName(Entry))
		Label.Text = (Cost == "Coming Soon") and Cost or ("Buy For " .. Cost)
		MenuController.ButtonColor(Spawn, Cost == "Coming Soon" and 2 or 1)
		return
	end

	if Entry.Currency == "Robux" then
		local Cost = RobuxText(Entry.Price)
		-- "Buy For Coming Soon" is not a sentence. A boat with no dev product yet says only that.
		Label.Text = (Cost == "Coming Soon") and Cost or ("Buy For " .. Cost)
		MenuController.ButtonColor(Spawn, Cost == "Coming Soon" and 2 or 1)
		return
	end

	local Price = CashPrice(Entry)
	Label.Text = "Buy For " .. Commas(Price) .. " Cash"
	-- Green when affordable, red when not. Cosmetic only - the server charges and refuses on its own.
	MenuController.ButtonColor(Spawn, GetCash() >= (tonumber(Price) or 0) and 3 or 2)
end

local function SpawnOwnedBoat(BoatName)
	local Dock = CurrentDock
	CloseAll()

	local Ok, Boat = pcall(function()
		return Remotes.SpawnBoat:InvokeServer(BoatName, Dock)
	end)
	if not (Ok and Boat) then
		return
	end

	-- Dropped straight into the wheel, so buying a boat ends with sailing it rather than with another
	-- walk down the jetty.
	local Seats = Boat:WaitForChild(BoatConfig.SeatsFolderName, 5)
	local Driver = Seats and Seats:WaitForChild(BoatConfig.DriverSeatName, 5)
	if not Driver then
		return
	end

	local Character = LocalPlayer.Character
	if Character then
		Character:PivotTo(Driver.CFrame + Vector3.new(0, 3, 0))
		task.wait(0.2)
	end
	local BoatController = require(script.Parent:WaitForChild("BoatController"))
	BoatController.RequestSit(Driver)
end

-- Buy or spawn, whichever the player's ownership says this press means.
local function ActOn(BoatName)
	local Entry = BoatConfig.Get(BoatName)
	if not Entry then
		return
	end

	if GetOwned()[BoatName] then
		SpawnOwnedBoat(BoatName)
		return
	end

	-- A PASS BOAT prompts the GAMEPASS. Nothing is granted here: the server writes the boat when it
	-- sees the pass, and this fires the purchase again afterwards so that happens immediately rather
	-- than on the next join.
	if IsPassBoat(Entry) then
		if OwnsBoatPass(Entry) then
			-- Already owns the pass but the profile has not caught up - ask the server to reconcile.
			Remotes.PurchaseBoat:FireServer(BoatName)
			return
		end

		if PurchaseController then
			pcall(PurchaseController.PromptPass, PassName(Entry))
		end
		return
	end

	if Entry.Currency == "Robux" then
		if not IsPurchasable(Entry) then
			Notify.Error("Not on sale yet!")
			return
		end
		-- The receipt grants it; this only asks. The button flips on its own when BoatsOwned comes
		-- back replicated.
		if PurchaseController then
			pcall(PurchaseController.PromptProduct, Entry.Price)
		end
		return
	end

	if GetCash() < (tonumber(CashPrice(Entry)) or 0) then
		Notify.Error("Not enough cash!")
		return
	end

	Remotes.PurchaseBoat:FireServer(BoatName)
end

local function LoadSpecialView(BoatName)
	if not ChooseBoat then
		-- No preview GUI in the place: the card button is the buy/spawn button.
		ActOn(BoatName)
		return
	end

	-- A boat already out would sit in the shot, so it is put away before the preview goes up.
	Remotes.DespawnBoat:FireServer()

	Viewing = BoatName
	ClearPreviewModel()

	if not SavedCameraType then
		SavedCameraType = Camera.CameraType
		SavedCameraCFrame = Camera.CFrame
	end

	if Menu then
		Menu.Visible = false
	end
	ShowHud(false)

	local Cam = CurrentDock and CurrentDock:FindFirstChild("Cam", true)
	Camera.CameraType = Enum.CameraType.Scriptable
	if Cam then
		TweenService:Create(Camera, TweenInfo.new(1), { CFrame = Cam.CFrame }):Play()
	end

	ChooseBoat.Visible = true
	RefreshChooseButton()

	local Model = SpawnPreviewHull(BoatName)
	if Model and Cam then
		local Frame = Model:GetBoundingBox()
		TweenService:Create(Camera, TweenInfo.new(1), {
			CFrame = CFrame.lookAt(Cam.Position, Frame.Position),
		}):Play()
	end
end

local function RefreshCards()
	local Owned = GetOwned()
	for BoatName, Card in pairs(Cards) do
		local Inner = Card:FindFirstChild("Inner")
		if Inner then
			local Label = Inner.Button:FindFirstChild("TextLabel")
			if Label then
				Label.Text = Owned[BoatName] and "Spawn!" or "View"
			end

			-- Guarded by the attribute so the recolour runs once, not on every data update.
			if Owned[BoatName] and not Card:GetAttribute("SetAsOwned") then
				Card:SetAttribute("SetAsOwned", true)
				Inner.UIGradient.Color = ColorSequence.new({
					ColorSequenceKeypoint.new(0, Color3.fromRGB(53, 157, 255)),
					ColorSequenceKeypoint.new(1, Color3.fromRGB(190, 249, 255)),
				})
				Inner.UIStroke.Color = Color3.fromRGB(38, 105, 168)
			end
		end
	end
	RefreshChooseButton()
end

local function BuildCards()
	for _, Card in pairs(Cards) do
		Card:Destroy()
	end
	Cards = {}

	for Name, Entry in pairs(BoatConfig.Boats) do
		local Card = Template:Clone()
		Card.Name = Name
		Card.LayoutOrder = Entry.DisplayIndex or 99

		local Inner = Card.Inner
		Inner.Title.Text = Entry.DisplayName or Name
		Inner.Seats.Header.Text = tostring(Entry.Seats or "?") .. " Seats"
		Inner.Speed.Header.Text = BoatConfig.FormatSpeed(Entry.Speed, CountryCode)
		Inner.Icon.Image = (Entry.Icon ~= nil and Entry.Icon ~= "" and Entry.Icon) or Inner.Icon.Image

		if IsPassBoat(Entry) then
			-- Same treatment as a Robux boat: the formatted string carries its own glyph.
			Inner.Price.Text = RobuxText(PassName(Entry))
			Inner.Price.ImageLabel.Visible = false
			Inner.Price.Position = UDim2.fromScale(0.5, 0.77)
		elseif Entry.Currency == "Robux" then
			-- FormatProductCost draws its own Robux glyph, so the currency icon beside the number is
			-- hidden and the label recentred. Showing both is the doubled-glyph trap the merchant
			-- panel already walked into once.
			Inner.Price.Text = RobuxText(Entry.Price)
			Inner.Price.ImageLabel.Visible = false
			Inner.Price.Position = UDim2.fromScale(0.5, 0.77)
		else
			Inner.Price.Text = Commas(CashPrice(Entry))
			Inner.Price.ImageLabel.Image = BoatConfig.CashIcon
		end

		local Button = Inner.Button
		MenuController.Buttonize(Button.ActualButton, Button)
		Button.ActualButton.MouseButton1Click:Connect(function()
			LoadSpecialView(Name)
		end)
		Inner.ActualButton.MouseButton1Click:Connect(function()
			LoadSpecialView(Name)
		end)

		Card.Visible = true
		Card.Parent = Hold
		Cards[Name] = Card
	end

	RefreshCards()
end

local function OpenMenu(Dock)
	CurrentDock = Dock
	if Menu then
		Menu.Visible = true
	end
	RefreshCards()
end

-- A ship has ONE soundtrack, authored as the SoundId of the Music sound in its model. The track-picking
-- menu that used to live here - Timber 2's gramophone, its note prompt, its GalleonMusic panel and the
-- ChangeBoatMusic remote behind it - was removed at Marc's request. Nothing chooses music at runtime
-- any more, so there is no prompt to bind and no panel to open.
--
-- Worth knowing if it ever comes back: the note prompt and the driver's seat prompt were close enough
-- together to compete under ProximityPromptExclusivity.OnePerButton, which is why the music one had to
-- be moved off E and onto G. Removing it takes that clash with it.
local function BindDockPrompt(Prompt)
	if not Prompt:IsA("ProximityPrompt") or Prompt.Name ~= "BoatPrompt" then
		return
	end
	Prompt.Triggered:Connect(function(Player)
		if Player ~= LocalPlayer then
			return
		end
		-- Resolved at trigger time: the dock model is what carries SpawnPos and Cam, and it may not
		-- have finished parenting when the prompt was first seen.
		local Dock = Prompt:FindFirstAncestor(BoatConfig.DockModelName)
		if Dock then
			OpenMenu(Dock)
		end
	end)
end

local function BindChooseBoat()
	-- Marc flattened the panel: Title, Spawn and Close sit directly on the frame, with no Main wrapper.
	ChooseMain = ChooseBoat:FindFirstChild("Main") or ChooseBoat

	local Close = ChooseMain:FindFirstChild("Close")
	if Close then
		MenuController.Buttonize(Close, Close)
		Close.MouseButton1Click:Connect(function()
			CloseChooseBoat(true)
		end)
	end

	local Spawn = ChooseMain:FindFirstChild("Spawn")
	if Spawn and Spawn:FindFirstChild("ActualButton") then
		MenuController.Buttonize(Spawn.ActualButton, Spawn)
		Spawn.ActualButton.MouseButton1Click:Connect(function()
			if not Viewing then
				return
			end
			local Ok, Err = pcall(ActOn, Viewing)
			if not Ok then
				warn("[Boats] spawn press failed: " .. tostring(Err))
			end
		end)
	end

	ChooseBoat.Visible = false
end

function BoatMenuController.Start()
	if IsStarted or BoatConfig.Enabled == false then
		return
	end
	IsStarted = true

	task.spawn(function()
		Remotes = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Boats")

		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		GameUI = PlayerGui:WaitForChild("GameUI")
		Menu = GameUI:WaitForChild("BoatMenu")
		Hold = Menu.Inner.ScrollingFrame:WaitForChild("Hold")
		Template = Hold:WaitForChild("Example")

		pcall(function()
			PlayerDataClient = require(RivetClient:WaitForChild("Data"):WaitForChild("PlayerDataClient"))
		end)
		pcall(function()
			PurchaseController = require(RivetClient:WaitForChild("Commerce"):WaitForChild("PurchaseController"))
		end)

		-- MPH for the two countries that use it, KPH everywhere else. Fails often in Studio, so the
		-- pcall result is allowed to be nil and KPH is the fallback rather than an error.
		pcall(function()
			CountryCode = LocalizationService:GetCountryRegionForPlayerAsync(LocalPlayer)
		end)

		Menu.Visible = false
		Menu.Close.MouseButton1Click:Connect(CloseAll)
		MenuController.Buttonize(Menu.Close, Menu.Close)

		BuildCards()

		-- OPTIONAL AND WAITED FOR, not required at start. ChooseBoat is a separate ScreenGui that has
		-- to be dragged in from the Timber 2 place; until it exists the cards buy and spawn directly.
		task.spawn(function()
			local Found = GameUI:WaitForChild("ChooseBoat", 30)
			if not Found then
				warn("[Boats] no ChooseBoat frame - cards will buy and spawn without a preview")
				return
			end
			ChooseBoat = Found
			BindChooseBoat()
		end)

		-- Bound rather than polled, which is what lets the button flip from Buy to Spawn under the
		-- player's cursor the instant the purchase lands.
		if PlayerDataClient and PlayerDataClient.BindToUpdate then
			pcall(function()
				PlayerDataClient.BindToUpdate("BoatsOwned"):Connect(RefreshCards)
			end)
			pcall(function()
				PlayerDataClient.BindToUpdate("Wallet"):Connect(RefreshChooseButton)
			end)
		end

		-- Docks live on plot tiles, which stream in and out, so this watches rather than scans once.
		local Plots = workspace:WaitForChild("GAME"):WaitForChild("Plots")
		for _, D in ipairs(Plots:GetDescendants()) do
			BindDockPrompt(D)
		end
		Plots.DescendantAdded:Connect(BindDockPrompt)

	end)
end

return BoatMenuController
