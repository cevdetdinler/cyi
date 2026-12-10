-- ThankYouController.luau
-- The thank-you popup and the top-right notice, shown after any Robux purchase.
--
-- Driven off PurchaseController.Thanked, which RIVET already fires. PurchaseManager sends
-- ThankPurchase on EVERY paid route - developer products, game passes and subscriptions - so this
-- needs no per-product wiring and picks up anything added later on its own.
--
-- API:
--   ThankYouController.Start()
--   ThankYouController.Show()   -- for testing without spending Robux

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")

local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local PurchaseController = require(RivetClient:WaitForChild("Commerce"):WaitForChild("PurchaseController"))
local FireworkEffect = require(script.Parent.Parent:WaitForChild("Effects"):WaitForChild("FireworkEffect"))
local MenuExclusivity = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("MenuExclusivity"))

local ThankYouController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local Menu = nil
-- Set once the PlayerGui is resolved, so the hide/restore helpers can find the other menus.
local GameUI = nil

-- Menus hidden to make way for the popup, put back when it closes.
--
-- Only ever holds what was ACTUALLY open at the moment of the purchase, so Continue cannot open
-- something the player had already closed themselves.
local Suppressed = {}

-- Tuning kept here rather than in a config: nothing else in the game reads these, and a config entry
-- nobody shares is a file to keep in step for no gain.
local SOUND_NAME = "Purchase1"

-- FIREWORKS around the player, matching how the achievement reward does it.
--
-- Six rather than the achievement's three: this is the biggest moment in the game and it should read
-- as a bigger one, without needing a different effect.
local FIREWORK_COUNT = 6
local FIREWORK_SPREAD = 9

local function PlaySound(Name)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(Name, true)
	if not Template or not Template:IsA("Sound") then
		return
	end
	local Sound = Template:Clone()
	Sound.Parent = SoundService
	Sound:Play()
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
end

-- Fireworks ringed around the player.
--
-- Placed EVENLY around them rather than at random: several random points can land almost on top of
-- each other and read as one firework rather than six. Same reasoning as the achievement reward, and
-- the same shared effect, so a change to how a firework looks lands everywhere at once.
local function PlayFireworks()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	local Origin = Root.Position

	for Index = 1, FIREWORK_COUNT do
		local Angle = (math.pi * 2) * ((Index - 1) / FIREWORK_COUNT)
		local Offset = Vector3.new(math.cos(Angle) * FIREWORK_SPREAD, 0, math.sin(Angle) * FIREWORK_SPREAD)

		FireworkEffect.Play(Origin + Offset, {
			AssetFolder = "FX_Assets",
			AssetName = "Firework",
			Count = 1,
			StartHeight = 2,
			LaunchStuds = 16,
			LaunchSeconds = 0.4,
			BurstSeconds = 0.25,
			FlySeconds = 0.4,
			SpreadStuds = 0,
			-- Staggered, or six bursting on one frame reads as a single large bang.
			StaggerSeconds = Index * 0.1,
			HeightVariance = 0,
		})
	end
end

-- Hides whatever menu is open behind the popup.
--
-- The list comes from MenuExclusivity rather than a copy kept here: it is already the definitive set
-- of "things that are a menu", and its own header warns that a menu added later must be registered.
-- A second list would mean a new menu shows through the popup until someone remembers to update both.
local function HideOpenMenus()
	Suppressed = {}
	if not GameUI then
		return
	end

	for _, Name in ipairs(MenuExclusivity.GetMenuNames()) do
		local Frame = GameUI:FindFirstChild(Name)
		if Frame and Frame:IsA("GuiObject") and Frame.Visible then
			Frame.Visible = false
			-- Marked so the owner can CANCEL its restore. A purchase can make the very menu that was
			-- open stop being valid - buying the starter pack retires the offer - and putting it back
			-- afterwards shows a panel for something that no longer exists.
			Frame:SetAttribute("ThankYouSuppressed", true)
			table.insert(Suppressed, Frame)
		end
	end
end

-- Puts them back, if they still exist.
--
-- A menu can be destroyed and rebuilt while the popup is up - several are rebuilt on respawn - so a
-- stale reference is expected rather than exceptional.
local function RestoreMenus()
	for _, Frame in ipairs(Suppressed) do
		if Frame and Frame.Parent then
			-- Only if nobody cancelled it while the popup was up. Clearing the attribute is how a
			-- controller says "this menu is finished with" - the purchase it was showing has happened.
			if Frame:GetAttribute("ThankYouSuppressed") then
				Frame.Visible = true
			end
			Frame:SetAttribute("ThankYouSuppressed", nil)
		end
	end
	Suppressed = {}
end

function ThankYouController.Show()
	-- Hidden BEFORE the popup is shown, or both are on screen for a frame. This popup is deliberately
	-- outside MenuExclusivity, so nothing else would close them for us.
	HideOpenMenus()

	if Menu then
		Menu.Visible = true
	end
	PlayFireworks()
	PlaySound(SOUND_NAME)
	-- The firework bang, on top of the purchase chime - one is a UI sound and the other is the thing
	-- happening in the world.
	PlaySound("Fireworks")
end

function ThankYouController.Hide()
	if Menu then
		Menu.Visible = false
	end
	RestoreMenus()
end

function ThankYouController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		GameUI = PlayerGui:WaitForChild("GameUI", 20)
		if not GameUI then
			return
		end

		Menu = GameUI:WaitForChild("ThankYouMenu", 20)

		if Menu then
			Menu.Visible = false

			local Inner = Menu:FindFirstChild("Inner")
			local Continue = Inner and Inner:FindFirstChild("Continue")
			local Actual = Continue and Continue:FindFirstChild("ActualButton")
			if Actual then
				MenuController.Buttonize(Actual, Continue:FindFirstChildOfClass("UIScale") or Continue,
					1.06, { IconRotation = false })
				Actual.Activated:Connect(function()
					ThankYouController.Hide()
					PlaySound("MenuCancel")
				end)
			end

			-- The inherited X still closes it, so the popup cannot trap a player who does not want to
			-- press Continue.
			local Close = Menu:FindFirstChild("Close")
			if Close then
				MenuController.Buttonize(Close, Close, 1.06, { IconRotation = false })
				Close.Activated:Connect(function()
					ThankYouController.Hide()
					PlaySound("MenuCancel")
				end)
			end
		end

		-- RIVET fires this for every paid route. Started explicitly, because Thanked only fires once
		-- PurchaseController.Start has bound the remote.
		PurchaseController.Start()
		PurchaseController.Thanked:Connect(function()
			ThankYouController.Show()
		end)
	end)
end

return ThankYouController
