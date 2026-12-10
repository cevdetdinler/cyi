-- DecorShopCards.luau
-- Fills one Decor Shop card (a clone of DecorShopMenu's CardTemplate) from a DecorationConfig item:
-- the name, its category where the rarity sat, the model itself in 3D, and the Gem price. (v3.9.532)
--
-- DEPENDENCY-FREE on purpose (only ReplicatedStorage), so the same code builds the real cards in-game
-- (DecorShopController) and the preview cards authored into the menu in Studio.
--
-- UNLIMITED STOCK: the card has no stock count and no SOLD overlay. Gems only: no Robux button.
--
-- API:
--   DecorShopCards.Fill(Card, Id) -> boolean      (false if the id or its model is missing)
--   DecorShopCards.FormatPrice(Number) -> string  (12500 -> "12,500")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DecorationConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("DecorationConfig"))

local DecorShopCards = {}

local FIELD_OF_VIEW = 35
-- Seen from the front-right and a little above, like a shop photo.
local VIEW_DIRECTION = Vector3.new(0.75, 0.55, -1).Unit

function DecorShopCards.FormatPrice(Number)
	local Text = tostring(math.floor(tonumber(Number) or 0))
	local Formatted = Text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (Formatted:gsub("^,", ""))
end

local function GetModel(Id)
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local Game = Assets and Assets:FindFirstChild("GAME")
	local Folder = Game and Game:FindFirstChild(DecorationConfig.ModelFolder or "Decorations")
	return Folder and Folder:FindFirstChild(Id)
end

-- The model, framed to fill the picture whatever its size.
local function FillView(View, Id)
	View:ClearAllChildren()
	local Template = GetModel(Id)
	if not Template then
		return false
	end

	local Model = Template:Clone()
	for _, Descendant in ipairs(Model:GetDescendants()) do
		if Descendant:IsA("BaseScript") or Descendant:IsA("Sound") or Descendant:IsA("ParticleEmitter")
			or Descendant:IsA("ProximityPrompt") or Descendant:IsA("BillboardGui") then
			Descendant:Destroy()
		end
	end
	Model.Parent = View

	local BoxCFrame, BoxSize
	if Model:IsA("Model") then
		BoxCFrame, BoxSize = Model:GetBoundingBox()
	elseif Model:IsA("BasePart") then
		BoxCFrame, BoxSize = Model.CFrame, Model.Size
	else
		return false
	end

	local Radius = BoxSize.Magnitude / 2
	-- 0.8 of the bounding SPHERE (v3.9.533): the sphere is loose round flat or long pieces, so a full fit
	-- left them small in the picture.
	local Distance = Radius / math.sin(math.rad(FIELD_OF_VIEW / 2)) * 0.8
	local Centre = BoxCFrame.Position
	local Eye = Centre + BoxCFrame:VectorToWorldSpace(VIEW_DIRECTION) * Distance

	local Camera = Instance.new("Camera")
	Camera.FieldOfView = FIELD_OF_VIEW
	Camera.CFrame = CFrame.lookAt(Eye, Centre)
	Camera.Parent = View
	View.CurrentCamera = Camera
	return true
end

local function GetView(Card)
	local Icon = Card:FindFirstChild("Icon")
	if not Icon then
		return nil
	end
	local View = Icon:FindFirstChild("View")
	if not View then
		View = Instance.new("ViewportFrame")
		View.Name = "View"
		View.Size = UDim2.fromScale(1, 1)
		View.BackgroundTransparency = 1
		View.Ambient = Color3.fromRGB(200, 200, 200)
		View.LightColor = Color3.fromRGB(255, 255, 255)
		View.LightDirection = Vector3.new(-1, -2, 1)
		View.Parent = Icon
	end
	Icon.Image = ""
	return View
end

function DecorShopCards.Fill(Card, Id)
	local Item = DecorationConfig.Items[Id]
	if not Item then
		return false
	end

	local NameLabel = Card:FindFirstChild("ItemName")
	if NameLabel then
		NameLabel.Text = Item.DisplayName or Id
	end

	-- Decorations have no rarity, so the category sits in that slot.
	local RarityLabel = Card:FindFirstChild("Rarity")
	if RarityLabel then
		RarityLabel.Text = string.upper(Item.Category or "")
	end

	local Tag = Card:FindFirstChild("PriceTag")
	local Price = Tag and Tag:FindFirstChild("Price")
	if Price then
		Price.Text = DecorShopCards.FormatPrice(Item.Price)
	end

	local View = GetView(Card)
	local Shown = View and FillView(View, Id) or false

	Card:SetAttribute("DecorId", Id)
	Card:SetAttribute("Category", Item.Category)
	Card:SetAttribute("SearchText", string.lower((Item.DisplayName or Id) .. " " .. (Item.Category or "")))
	return Shown
end

return DecorShopCards
