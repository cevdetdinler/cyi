-- ItemVariantStyle.luau
-- Makes Golden and Diamond fish LOOK golden and diamond in the UI (v3.9.240, Marc: "current fish icons
-- for golden and diamond is the same" - option 2, no new art).
--
-- Every variant shares its base fish's image (FishingConfig.AllItems copies Fish.Icon), so a Golden
-- Carp and a Carp were indistinguishable in the bag. This styles the CARD the icon sits on:
--   CARD    a layer inside the card, above its own background and below the icon and text: a gold or
--           ice gradient fill, a matching border, and a white glint that sweeps across it
--   TINT    Diamond - a UIGradient on the icon, multiplying it towards ice-blue
--           Golden  - a FLAT ImageColor3 gold on the icon (v3.9.241, Marc: "do flat tint on every golden
--           fish"). Previewed first: brassy-gold on green fish (Carp), murky on blue ones (Shark) - his
--           call, made with both screenshots in hand.
--
-- WHY THE CARD AND NOT THE FISH (tried first, same version): a UIGradient MULTIPLIES, so it can only
-- darken towards a colour. These fish are grey-green, and grey-green x gold is olive - a lighter gold
-- made no visible difference. Blue survives a multiply, which is why Diamond keeps its icon tint.
--
-- A LAYER, NOT AN EDIT OF THE CARD. Merchant and loot cards are painted by rarity in code, reading the
-- card's own UIGradient and UIStroke; touching those would fight that painter and lose whenever it ran
-- second. A child Frame is invisible to it (FindFirstChildOfClass only looks at direct children).
--
-- A STOPGAP UNTIL REAL ART. If the variants ever get their own images, set them in FishingConfig and
-- this still layers on top harmlessly - or drop the calls.
--
-- WHAT COUNTS AS A VARIANT is decided by FishingConfig, not by spelling: a Variants prefix followed by
-- a real fish. So GoldPotion, GoldenTree or anything else that happens to start with "Gold" is never
-- touched.
--
-- IDEMPOTENT. Apply removes what it added before, so a reused icon that changes item is restyled or
-- cleared correctly, and calling it twice adds nothing.
--
-- API:
--   ItemVariantStyle.GetVariant(ItemName) -> "Golden" | "Diamond" | nil
--   ItemVariantStyle.Apply(ImageLabel, ItemName)   styles the icon AND its parent card

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local FishingConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("FishingConfig"))

local ItemVariantStyle = {}

local TINT_NAME = "_VariantTint"
local CARD_NAME = "_VariantCard"
-- Left over from the first attempt (a glint on the icon). Still cleared, so an icon styled by an older
-- build in the same session does not keep it.
local OLD_SHINE_NAME = "_VariantShine"

-- Per variant prefix.
--   CardTop/CardBottom   the fill, light at the top and deeper at the bottom so it reads as metal
--   CardFill             how much of the card's own background shows through (0 = none)
--   Border               the border colour, deliberately darker than the fill so the edge holds
--   IconTint             a gradient over the fish; nil = none
--   IconColor            a flat ImageColor3 on the fish; nil = none. The icon's own colour is saved in
--                        an attribute first and restored by Clear, so a reused icon is never left tinted
--   GlintAlpha/Seconds/Every   the sweep: its strength, its speed, and the pause between sweeps
local Styles = {
	Golden = {
		CardTop = Color3.fromRGB(255, 238, 140),
		CardBottom = Color3.fromRGB(245, 170, 25),
		CardFill = 0.08,
		Border = Color3.fromRGB(190, 115, 0),
		IconTint = nil,
		IconColor = Color3.fromRGB(255, 205, 70),
		GlintAlpha = 0.3,
		GlintSeconds = 0.8,
		GlintEvery = 2.2,
	},
	Diamond = {
		CardTop = Color3.fromRGB(230, 250, 255),
		CardBottom = Color3.fromRGB(105, 195, 255),
		CardFill = 0.08,
		Border = Color3.fromRGB(40, 140, 220),
		IconTint = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(225, 250, 255)),
			ColorSequenceKeypoint.new(0.5, Color3.fromRGB(120, 205, 255)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(225, 250, 255)),
		}),
		GlintAlpha = 0.2,
		GlintSeconds = 0.6,
		GlintEvery = 1.4,
	},
}

function ItemVariantStyle.GetVariant(ItemName)
	if type(ItemName) ~= "string" then
		return nil
	end
	for _, Variant in ipairs(FishingConfig.Variants or {}) do
		local Prefix = Variant.Prefix
		if type(Prefix) == "string" and ItemName:sub(1, #Prefix) == Prefix
			and FishingConfig.GetFish(ItemName:sub(#Prefix + 1)) then
			return Prefix
		end
	end
	return nil
end

local BASE_COLOR_ATTRIBUTE = "_VariantBaseColor"

local function Clear(Icon, Card)
	local Base = Icon:GetAttribute(BASE_COLOR_ATTRIBUTE)
	if typeof(Base) == "Color3" then
		Icon.ImageColor3 = Base
		Icon:SetAttribute(BASE_COLOR_ATTRIBUTE, nil)
	end
	for _, Name in ipairs({ TINT_NAME, OLD_SHINE_NAME }) do
		local Old = Icon:FindFirstChild(Name)
		if Old then
			Old:Destroy()
		end
	end
	local OldCard = Card and Card:FindFirstChild(CARD_NAME)
	if OldCard then
		OldCard:Destroy()
	end
end

local function Corner(Parent, From)
	local Source = From and From:FindFirstChildOfClass("UICorner")
	if Source then
		local Copy = Instance.new("UICorner")
		Copy.CornerRadius = Source.CornerRadius
		Copy.Parent = Parent
	end
end

-- The card layer. Sized to the card, drawn just under the icon: with Sibling ZIndex a child always
-- draws over its parent, and among the card's children it sits one below the icon - above an authored
-- background image (the inventory's BackgroundGradient is ZIndex 1), below the icon, count and label.
local function BuildCard(Card, Icon, Style)
	local Layer = Instance.new("Frame")
	Layer.Name = CARD_NAME
	Layer.Size = UDim2.fromScale(1, 1)
	Layer.Position = UDim2.fromScale(0, 0)
	Layer.AnchorPoint = Vector2.zero
	Layer.BackgroundColor3 = Color3.new(1, 1, 1)
	Layer.BackgroundTransparency = Style.CardFill
	Layer.BorderSizePixel = 0
	Layer.ZIndex = math.max(1, Icon.ZIndex - 1)
	Layer.Active = false
	Layer.Interactable = false
	Corner(Layer, Card)

	local Fill = Instance.new("UIGradient")
	Fill.Color = ColorSequence.new(Style.CardTop, Style.CardBottom)
	Fill.Rotation = 90
	Fill.Parent = Layer

	-- Drawn over the card's own border, at its thickness, so the variant owns the whole edge.
	local CardStroke = Card:FindFirstChildOfClass("UIStroke")
	local Border = Instance.new("UIStroke")
	Border.Color = Style.Border
	Border.Thickness = CardStroke and CardStroke.Thickness or 3
	Border.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	Border.Parent = Layer

	-- THE GLINT: a white sheet whose gradient hides all of it but a slim diagonal band, swept across by
	-- tweening the Offset. Loops forever and dies with the instance, so nothing has to stop it.
	local Glint = Instance.new("Frame")
	Glint.Name = "Glint"
	Glint.Size = UDim2.fromScale(1, 1)
	Glint.BackgroundColor3 = Color3.new(1, 1, 1)
	Glint.BackgroundTransparency = 0
	Glint.BorderSizePixel = 0
	Glint.ZIndex = Layer.ZIndex
	Glint.Active = false
	Glint.Interactable = false
	Corner(Glint, Card)

	local Band = Instance.new("UIGradient")
	Band.Rotation = 25
	Band.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.4, 1),
		NumberSequenceKeypoint.new(0.5, Style.GlintAlpha),
		NumberSequenceKeypoint.new(0.6, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	Band.Offset = Vector2.new(-1, 0)
	Band.Parent = Glint
	Glint.Parent = Layer

	Layer.Parent = Card

	TweenService:Create(Band,
		TweenInfo.new(Style.GlintSeconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, false, Style.GlintEvery),
		{ Offset = Vector2.new(1, 0) }):Play()
end

function ItemVariantStyle.Apply(Icon, ItemName)
	if typeof(Icon) ~= "Instance" or not (Icon:IsA("ImageLabel") or Icon:IsA("ImageButton")) then
		return
	end
	-- The card is the icon's parent in all three places that call this (inventory cell, merchant sell
	-- slot, loot tile). Anything else is styled on the icon only.
	local Card = Icon.Parent
	if not (Card and Card:IsA("GuiObject")) then
		Card = nil
	end
	Clear(Icon, Card)

	local Style = Styles[ItemVariantStyle.GetVariant(ItemName) or ""]
	if not Style then
		return
	end

	if Card then
		BuildCard(Card, Icon, Style)
	end

	-- An icon that already carries an AUTHORED gradient is left alone: a GuiObject renders one
	-- UIGradient, and fighting an artist's choice for which one wins is worse than no tint.
	if Style.IconColor then
		Icon:SetAttribute(BASE_COLOR_ATTRIBUTE, Icon.ImageColor3)
		Icon.ImageColor3 = Style.IconColor
	end

	if Style.IconTint and not Icon:FindFirstChildOfClass("UIGradient") then
		local Tint = Instance.new("UIGradient")
		Tint.Name = TINT_NAME
		Tint.Color = Style.IconTint
		Tint.Rotation = 60
		Tint.Parent = Icon
	end
end

return ItemVariantStyle
