local Mouse = {}

local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local GamepadService = game:GetService("GamepadService")

local Inset = GuiService:GetGuiInset()
local Camera = workspace.CurrentCamera

local selectParams = RaycastParams.new()
selectParams.FilterType = Enum.RaycastFilterType.Include
selectParams.FilterDescendantsInstances = {workspace}

Mouse.Position = Vector2.new()
Mouse.SafePosition = Vector2.new()

local ClickedEvent = Instance.new("BindableEvent")
local ReleasedEvent = Instance.new("BindableEvent")
local PlatformEvent = Instance.new("BindableEvent")

local PlatformSort = {
	[Enum.UserInputType.Keyboard] = "PC",
	[Enum.UserInputType.MouseWheel] = "PC",
	[Enum.UserInputType.MouseMovement] = "PC",
	[Enum.UserInputType.Touch] = "Mobile",
	[Enum.UserInputType.MouseButton1] = "PC",
	[Enum.UserInputType.Gamepad1] = "Console",
	[Enum.UserInputType.Gamepad2] = "Console",
}

local function GetPlatform()
	local LIT = UserInputService:GetLastInputType()
	if PlatformSort[LIT] then
		return PlatformSort[LIT]
	end
	return "PC"
end

local FakeMouse = game.Players.LocalPlayer:GetMouse()
Mouse.Platform = GetPlatform()


UserInputService.LastInputTypeChanged:Connect(function()
	local Last = Mouse.Platform
	local New = GetPlatform()
	if New ~= Last then
		Mouse.Platform = New
		PlatformEvent:Fire(Mouse.Platform)
	end
end)



Mouse.PlatformChanged = PlatformEvent.Event

local function Get3DData(CustomParams,CustomPos)
	local Pos = CustomPos and CustomPos or Mouse.Position
	local RayData = Camera:ScreenPointToRay(Pos.X, Pos.Y, 1) --Inset is not needed for ScreenPointToRay
	local Result = workspace:Raycast(RayData.Origin, RayData.Direction*100, CustomParams and CustomParams or selectParams)
	return Result
end

function Mouse.GetHit(CustomParams,CustomPos)
	local Result = Get3DData(CustomParams,CustomPos)
	return Result and Result.Instance or nil
end

local function RegisterClick(GPE)
	local Data = Get3DData()
	ClickedEvent:Fire(Data and Data.Instance or nil,GPE)

end

Mouse.GetMouseData = Get3DData

function Mouse:ControllerMoved(Position)
	Mouse.Position = Position
end

UserInputService.InputBegan:Connect(function(Input,GPE)
	if GPE then return end
	if Input.UserInputType == Enum.UserInputType.MouseButton1 and Input.UserInputState == Enum.UserInputState.Begin then
		Mouse.Position = Vector2.new(Input.Position.X,Input.Position.Y)
		RegisterClick()
	end
	if Input.UserInputType == Enum.UserInputType.Gamepad1 and Input.KeyCode == Enum.KeyCode.ButtonR2 then
		RegisterClick()
	end
end)
UserInputService.InputEnded:Connect(function(Input,GPE)
	--if GPE then return end
	if Input.UserInputType == Enum.UserInputType.MouseButton1 and Input.UserInputState == Enum.UserInputState.End then
		ReleasedEvent:Fire()
	end
	if Input.UserInputType == Enum.UserInputType.Gamepad1 and Input.KeyCode == Enum.KeyCode.ButtonR2 then
		ReleasedEvent:Fire()
	end
	if Input.UserInputType == Enum.UserInputType.Gamepad1 and Input.KeyCode == Enum.KeyCode.ButtonA then
		ReleasedEvent:Fire()
	end
end)
UserInputService.InputChanged:Connect(function(Input, GPE)
	if GPE then return end
	if Input.UserInputType == Enum.UserInputType.Gamepad1 then
		if Input.KeyCode == Enum.KeyCode.Thumbstick1 then
			Mouse.Position = Vector2.new(Input.Position.X,Input.Position.Y)
		end
	end
end)
UserInputService.InputEnded:Connect(function(Input,GPE)
	if GPE then return end
	if Input.UserInputType == Enum.UserInputType.Gamepad1 then
		if Input.KeyCode == Enum.KeyCode.Thumbstick1 then
			Mouse.Position = Vector2.new(Input.Position.X,Input.Position.Y)
		end
	end
end)

UserInputService.InputChanged:Connect(function(Input,GPE)
	--if GPE then return end
	if Input.UserInputType == Enum.UserInputType.MouseMovement then
		Mouse.Position = Vector2.new(Input.Position.X,Input.Position.Y)
	end
end)

FakeMouse.Move:Connect(function()
	if GamepadService.GamepadCursorEnabled then
		Mouse.Position = Vector2.new(FakeMouse.X,FakeMouse.Y)	
	end
end)

GamepadService:GetPropertyChangedSignal("GamepadCursorEnabled"):Connect(function()
	if not GamepadService.GamepadCursorEnabled then
		Mouse.Position = Vector2.new(Camera.ViewportSize.X/2,Camera.ViewportSize.Y/3) --Eyeballing this	
	end
end)


UserInputService.TouchStarted:Connect(function(Input,GPE)
	--if GPE then return end
	Mouse.Position = Input.Position
	RegisterClick(GPE and true or false)
	if not GPE then
		Mouse.SafePosition = Vector2.new(Input.Position.X,Input.Position.Y)
	end
end)

UserInputService.TouchEnded:Connect(function(Input,GPE)
	--if GPE then return end
	Mouse.Position = Input.Position
	ReleasedEvent:Fire()
	if not GPE then
		Mouse.SafePosition = Vector2.new(Input.Position.X,Input.Position.Y)
	end
end)

UserInputService.TouchMoved:Connect(function(Input,GPE)
	Mouse.Position = Vector2.new(Input.Position.X,Input.Position.Y)
	if not GPE then
		Mouse.SafePosition = Vector2.new(Input.Position.X,Input.Position.Y)
	end
end)


Mouse.Clicked = ClickedEvent.Event
Mouse.Released = ReleasedEvent.Event

return Mouse