local function UpdateScale()
	script.Parent.CellSize = UDim2.new(script.Parent.CellSize.X.Scale, 0, 0, 0.1 * script.Parent.Parent.AbsoluteSize.Y)
	script.Parent.Parent.Parent.CanvasSize = UDim2.new(0, 0, .1, script.Parent.AbsoluteContentSize.Y)
end

script.Parent:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(UpdateScale)
UpdateScale()