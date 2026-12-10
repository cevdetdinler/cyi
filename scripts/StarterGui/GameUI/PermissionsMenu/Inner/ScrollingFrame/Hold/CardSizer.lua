-- CardSizer.client.luau
-- Makes the island-helper cards follow the screen instead of staying 104px tall on every device.
--
-- WHY THE CARD IS SIZED IN PIXELS AND STAYS THAT WAY
--   It lives in a ScrollingFrame with AutomaticCanvasSize = Y. A SCALE height inside one of those is
--   measured against a height it is itself helping to decide, and Roblox settles that circle at an
--   inconsistent fixed point - the bug behind GAME v3.9.14 and v3.9.16. So the card, its avatar, its
--   toggle and its labels all stay in offsets, which is correct for the canvas and wrong for the
--   screen: on a phone the panel is a third of the pixels and the cards were still 104 tall, so one
--   and a half of them filled the list.
--
-- ONE UIScale ON THE CANVAS fixes every authored offset at once - card height, avatar, toggle, list
-- padding - with one number, rather than re-authoring each of them in scale and reintroducing the
-- circularity. The Hold's WIDTH is then set to 1/Scale so the rendered width still spans the frame,
-- which the scale would otherwise shrink too.
--
-- Same shape as ExclusiveShopMenu.Inner.ScrollingFrame.Hold.RowSizer (v3.9.14).

-- How many cards should fill the list. 3.4 is what the desktop layout already shows, so a desktop
-- player sees no change at all and the scale sits at exactly 1.
local CardsVisible = 3.4

-- Below this the text stops being legible, so a very short list window gets fewer whole cards
-- rather than unreadable ones.
local MinScale = 0.45

-- Above 1 the cards would be bigger than authored, which on a tall window just wastes the space.
local MaxScale = 1

local Hold = script.Parent
local Scroll = Hold.Parent

-- The template lives OUTSIDE the Hold, under Inner.Templates, because the controller clones from it.
-- Read from there rather than from a live card: the list is empty until someone else is on the
-- island, and an empty list still has to be sized correctly for the first card that arrives.
local Menu = Hold:FindFirstAncestor("PermissionsMenu")
local Templates = Menu and Menu:FindFirstChild("Inner") and Menu.Inner:FindFirstChild("Templates")
local Reference = Templates and Templates:FindFirstChild("PlayerCardTemplate")

local Scale = Hold:FindFirstChildOfClass("UIScale")
if not Scale then
	Scale = Instance.new("UIScale")
	Scale.Name = "CardScale"
	Scale.Parent = Hold
end

local function Resize()
	if not Reference or not Scroll:IsA("ScrollingFrame") then
		return
	end

	local CardHeight = Reference.Size.Y.Offset
	local Window = Scroll.AbsoluteSize.Y
	if CardHeight < 1 or Window < 1 then
		return
	end

	local Wanted = math.clamp(Window / (CardHeight * CardsVisible), MinScale, MaxScale)
	Scale.Scale = Wanted
	Hold.Size = UDim2.new(1 / Wanted, 0, Hold.Size.Y.Scale, Hold.Size.Y.Offset)
end

Scroll:GetPropertyChangedSignal("AbsoluteSize"):Connect(Resize)

-- The panel is built and sized while it is HIDDEN, where AbsoluteSize is zero, so the first useful
-- measurement only exists once it has been shown. Deferred because the menu's own controller and
-- LayoutController both write the size on the frame it becomes visible.
local Ancestor = Menu
while Ancestor and Ancestor:IsA("GuiObject") do
	Ancestor:GetPropertyChangedSignal("Visible"):Connect(function()
		task.defer(Resize)
	end)
	Ancestor = Ancestor.Parent
end

local Camera = workspace.CurrentCamera
if Camera then
	Camera:GetPropertyChangedSignal("ViewportSize"):Connect(Resize)
end

Resize()
