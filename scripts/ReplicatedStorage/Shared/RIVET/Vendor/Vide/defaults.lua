

local v1 = game and Enum or require("../test/mock").Enum
local v2 = game and Color3 or require("../test/mock").Color3

return {
	CanvasGroup = nil,
	Part = {
		Size = Vector3.new(1, 1, 1),
		Anchored = true,
		Material = v1.Material.SmoothPlastic
	},
	BillboardGui = {
		ResetOnSpawn = false,
		ZIndexBehavior = v1.ZIndexBehavior.Sibling
	},
	Frame = {
		BorderSizePixel = 0,
		BackgroundColor3 = v2.new(1, 1, 1),
		BorderColor3 = v2.new(0, 0, 0)
	},
	ImageButton = {
		BorderSizePixel = 0,
		AutoButtonColor = false,
		BackgroundColor3 = v2.new(1, 1, 1),
		BorderColor3 = v2.new(0, 0, 0)
	},
	ImageLabel = {
		BorderSizePixel = 0,
		BackgroundColor3 = v2.new(1, 1, 1),
		BorderColor3 = v2.new(0, 0, 0)
	},
	ScreenGui = {
		ResetOnSpawn = false,
		ZIndexBehavior = v1.ZIndexBehavior.Sibling
	},
	ScrollingFrame = {
		BorderSizePixel = 0,
		BackgroundColor3 = v2.new(1, 1, 1),
		BorderColor3 = v2.new(0, 0, 0),
		ScrollBarImageColor3 = v2.new(0, 0, 0)
	},
	SurfaceGui = {
		ResetOnSpawn = false,
		PixelsPerStud = 50,
		ZIndexBehavior = v1.ZIndexBehavior.Sibling,
		SizingMode = v1.SurfaceGuiSizingMode.PixelsPerStud
	},
	TextBox = {
		BorderSizePixel = 0,
		ClearTextOnFocus = false,
		Text = "",
		BackgroundColor3 = v2.new(1, 1, 1),
		BorderColor3 = v2.new(0, 0, 0),
		Font = v1.Font.SourceSans,
		TextColor3 = v2.new(0, 0, 0)
	},
	TextButton = {
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
		BackgroundColor3 = v2.new(1, 1, 1),
		BorderColor3 = v2.new(0, 0, 0),
		Font = v1.Font.SourceSans,
		TextColor3 = v2.new(0, 0, 0)
	},
	TextLabel = {
		BorderSizePixel = 0,
		Text = "",
		BackgroundColor3 = v2.new(1, 1, 1),
		BorderColor3 = v2.new(0, 0, 0),
		Font = v1.Font.SourceSans,
		TextColor3 = v2.new(0, 0, 0)
	},
	UIListLayout = {
		SortOrder = v1.SortOrder.LayoutOrder
	},
	UIGridLayout = {
		SortOrder = v1.SortOrder.LayoutOrder
	},
	UITableLayout = {
		SortOrder = v1.SortOrder.LayoutOrder
	},
	UIPageLayout = {
		SortOrder = v1.SortOrder.LayoutOrder
	},
	VideoFrame = {
		BorderSizePixel = 0,
		BackgroundColor3 = v2.new(1, 1, 1),
		BorderColor3 = v2.new(0, 0, 0)
	},
	ViewportFrame = {
		BorderSizePixel = 0,
		BackgroundColor3 = v2.new(1, 1, 1),
		BorderColor3 = v2.new(0, 0, 0)
	}
}
