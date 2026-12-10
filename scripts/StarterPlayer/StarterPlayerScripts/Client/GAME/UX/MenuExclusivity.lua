-- MenuExclusivity.luau
-- Only one menu on screen at a time.
--
-- Watches every menu's Visible property rather than asking each controller to cooperate. That way no
-- existing controller needs changing, and one written LATER is covered automatically - a rule
-- everyone has to remember to follow is a rule that gets forgotten.
--
-- FAMILIES exist because some menus legitimately replace each other: the garden and its seed picker
-- are one flow, and the picker opening should not be treated as a rival to the garden. Within a
-- family nothing is closed; across families everything else is.
--
-- API:
--   MenuExclusivity.Start()

local Players = game:GetService("Players")

local MenuExclusivity = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

-- Menus that belong to the same flow. Opening one does not close its siblings.
local Families = {
	{ "GardenMenu", "SeedPickerMenu" },
	{ "KitchenMenu", "RecipePickerMenu" },
	{ "WorkersMenu", "ConfigurePanel", "HirePanel" },
	-- The catalogue and the preview are two halves of one flow: picking a boat opens the preview with
	-- the list still behind it, so they must not close each other.
	{ "BoatMenu", "ChooseBoat" },
}

-- Everything that counts as a menu. Anything not listed is ignored entirely, so HUD frames and
-- banners are never touched.
--
-- A MENU ADDED LATER MUST BE ADDED HERE. That is the one weakness of watching a fixed list: the
-- Upgrades and Lighthouse menus were both written after this module and opened alongside everything
-- else until they were listed. Validate() below warns about any GameUI frame named like a menu that is
-- missing from this list, so the next one is caught on the first playtest rather than by eye.
local Menus = {
	"AchievementsMenu",
	"MerchantMenu",
	"WorkersMenu",
	"ConfigurePanel",
	"HirePanel",
	"AxeUpgradeMenu",
	"PickaxeUpgradeMenu",
	"InventoryMenu",
	"GardenMenu",
	"SeedPickerMenu",
	"KitchenMenu",
	"RecipePickerMenu",
	"UpgradesMenu",
	"LighthouseMenu",
	"FairyMenu",
	"MysteryShopMenu",
	"EnchantShopMenu",
	"DecorationMenu", -- v3.9.461, the decoration shop (a copy of EnchantShopMenu)
	"DecorShopMenu", -- v3.9.556, the Decor Shop's pad menu (v3.9.529) - Validate flagged it opening alongside others
	"EggBuyMenu", -- v3.9.335, the pet egg's buy menu
	"FarmMenu", -- v3.9.369, the Animal Farm (BarnVisual)
	"DialogueFrame",
	"RewardsMenu",
	"ExclusiveShopMenu",
	"StarterPackMenu",
	"BoatMenu",
	-- Named for what it does rather than ending in Menu, so Validate below will never flag it missing -
	-- it has to be listed by hand or opening any other menu would leave the boat preview on screen.
	"ChooseBoat",
	-- Same trap as ChooseBoat: "Settings" contains neither "Menu" nor "Panel", so Validate would stay
	-- silent about it forever. Listed by hand when the settings menu was built in GAME v3.9.17.
	"Settings",
	-- Island Access. Opened from the same bar as Settings, so the two would otherwise sit on top of
	-- each other - both are corner buttons a player is likely to press in sequence.
	"PermissionsMenu",
	-- The welcome-back panel [v3.9.50]. Validate has been warning about this one on every single run
	-- and it was the exact thing the warning is for: it opens ITSELF on join, so it was guaranteed to
	-- be the menu sitting on top of whatever a player pressed first.
	--
	-- Listing it here buys three behaviours from one line, because MenuState reads this list and
	-- HudPushController reads MenuState: it now closes rivals, it counts as "a menu is open", and the
	-- HUD rails slide off the screen edge for it on phone like they do for every other panel.
	--
	-- SAFE TO BE CLOSED BY ANOTHER MENU. The offline payout is granted at JOIN, before this panel is
	-- even sent - the service says so on its own line 41 - so the panel is a receipt, not a claim, and
	-- dismissing it costs the player nothing. The one thing that does go with it is the 2X offer, which
	-- is equally true of pressing Continue.
	"OfflineEarningsMenu",
}

-- Frames that LOOK like menus but are deliberately excluded, so Validate stays quiet about them.
local NotMenus = {
	PlacementPrompt = true, -- a HUD prompt, shown while a menu may also be open

	-- THE PURCHASE RECEIPT, and it is NOT a peer of the menus above - it is a modal that sits over them
	-- and does its own suppression [Marc, v3.9.141: "remove the thank you menu exclusive warn"].
	--
	-- ThankYouController.HideOpenMenus walks THIS LIST, hides whatever is visible, and marks each frame
	-- with a ThankYouSuppressed attribute so RestoreMenus can put back exactly what it took down - and
	-- so an owner can cancel that restore when the purchase retires the very panel that was open.
	--
	-- LISTING IT IN Menus WOULD BREAK BOTH HALVES OF THAT:
	--   it walks the list it would now be in, so it can hide ITSELF
	--   CloseOthers hides rivals WITHOUT the attribute, so RestoreMenus would never bring them back
	--   and a menu opened afterwards would close the receipt the player has not read yet
	--
	-- So the warning was a false positive, not a missing registration. This is the mechanism that says
	-- so, rather than silencing Validate - which still catches the next real one.
	ThankYouMenu = true,
}

local FamilyOf = {}
for _, Group in ipairs(Families) do
	for _, Name in ipairs(Group) do
		FamilyOf[Name] = Group
	end
end

-- Set while this module is doing the closing, so hiding one menu does not re-enter and cascade.
local IsSuppressing = false

local function SameFamily(A, B)
	local Group = FamilyOf[A]
	if not Group then
		return false
	end
	for _, Name in ipairs(Group) do
		if Name == B then
			return true
		end
	end
	return false
end

local function CloseOthers(Opened, GameUI)
	IsSuppressing = true

	for _, Name in ipairs(Menus) do
		if Name ~= Opened and not SameFamily(Opened, Name) then
			local Frame = GameUI:FindFirstChild(Name)
			if Frame and Frame:IsA("GuiObject") and Frame.Visible then
				Frame.Visible = false
			end
		end
	end

	IsSuppressing = false
end

-- Warns about a GameUI frame named like a menu that nobody added to the list above.
--
-- This module is opt-in by name, which is exactly how the Upgrades and Lighthouse menus slipped
-- through - a rule everyone has to remember is a rule that gets forgotten, and the whole point of
-- watching Visible was to avoid that.
local function Validate(GameUI)
	local Known = {}
	for _, Name in ipairs(Menus) do
		Known[Name] = true
	end

	for _, Child in ipairs(GameUI:GetChildren()) do
		if Child:IsA("GuiObject") and not Known[Child.Name] and not NotMenus[Child.Name] then
			if Child.Name:find("Menu") or Child.Name:find("Panel") then
				warn(string.format(
					"MenuExclusivity: %s looks like a menu but is not listed, so it can open alongside others",
					Child.Name))
			end
		end
	end
end

-- Watches one menu for being opened.
--
-- Guarded against double binding, because a menu can be reached both by the initial pass and by the
-- ChildAdded hook below.
local Bound = {}

local function Watch(Frame, Name, GameUI)
	if Bound[Frame] or not Frame:IsA("GuiObject") then
		return
	end
	Bound[Frame] = true

	Frame:GetPropertyChangedSignal("Visible"):Connect(function()
		-- Only an OPENING matters. A menu closing should not drag others shut with it.
		if not Frame.Visible or IsSuppressing then
			return
		end
		CloseOthers(Name, GameUI)
	end)
end

-- The managed menu list, exposed so other systems do not keep a second copy of it.
--
-- ThankYouController hides whatever is open behind its popup and puts it back afterwards, and reading
-- this list is what stops that going stale the moment a fourteenth menu is added.
function MenuExclusivity.GetMenuNames()
	local Copy = {}
	for _, Name in ipairs(Menus) do
		table.insert(Copy, Name)
	end
	return Copy
end

function MenuExclusivity.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		if not GameUI then
			return
		end

		-- Bound as each menu ARRIVES, not from one non-yielding sweep.
		--
		-- GameUI replicates before its children do, so a FindFirstChild pass at startup silently missed
		-- whichever menus had not landed yet - and a menu with no listener never closes the others when
		-- it opens. That is why a panel could be left sitting open behind a newly opened one.
		--
		-- Each is waited for in its own thread so one missing menu cannot hold up the rest.
		for _, Name in ipairs(Menus) do
			task.spawn(function()
				local Frame = GameUI:WaitForChild(Name, 20)
				if Frame then
					Watch(Frame, Name, GameUI)
				else
					warn(string.format("MenuExclusivity: %s never appeared, so it is not managed", Name))
				end
			end)
		end

		-- Anything added later - a menu authored after this ran, or one rebuilt at runtime.
		GameUI.ChildAdded:Connect(function(Child)
			for _, Name in ipairs(Menus) do
				if Child.Name == Name then
					Watch(Child, Name, GameUI)
					return
				end
			end
		end)

		-- Deferred so it runs after the waits above have had a chance to resolve, rather than warning
		-- about menus that simply had not replicated yet.
		task.delay(5, function()
			Validate(GameUI)
		end)
	end)
end

return MenuExclusivity
