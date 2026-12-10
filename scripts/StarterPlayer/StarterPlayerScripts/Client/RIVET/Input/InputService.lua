-- InputService.lua
-- Shared client-side input state and click helpers for UI and world interaction.
--
-- API:
--   local InputService = require(Client.RIVET.Input.InputService)
--   InputService.Start()
--   InputService.Position -> Vector2
--   InputService.SafePosition -> Vector2
--   InputService.Platform -> "PC" | "Mobile" | "Console"
--   InputService.Clicked:Connect(function(HitInstance, WasGameProcessed) end)
--   InputService.Released:Connect(function() end)
--   InputService.PlatformChanged:Connect(function(NewPlatform) end)
--   InputService.GetMouseData(RaycastParams?, PositionOverride?) -> RaycastResult?
--   InputService.GetHit(RaycastParams?, PositionOverride?) -> Instance?
--   InputService.ControllerMoved(Position)
--
-- NOTES:
--   This is RIVET's replacement for OldCode.Input.
--   This module keeps a local cursor position for mouse, touch, and gamepad cursor flows.
--   SafePosition only updates from non-game-processed touch input and is useful for mobile UI placement.
--
--   Thumbstick input is deliberately NOT written into Position. A Thumbstick InputObject's Position
--   is a -1..1 deflection, not a screen coordinate, so feeding it in pinned the cursor to the
--   top-left pixel and made the ButtonR2 world-click raycast against the corner of the screen. On
--   console the cursor comes from GamepadService's virtual cursor (via LocalMouse.Move below), and
--   when that cursor is off, Position falls back to the fixed aim point set in the handler at the
--   bottom of Start().

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local GamepadService = game:GetService("GamepadService")
local Workspace = game:GetService("Workspace")

local Signal = require(script.Parent.Parent:WaitForChild("Core"):WaitForChild("Signal"))

local LocalPlayer = Players.LocalPlayer

local InputService = {
	Position = Vector2.zero,
	SafePosition = Vector2.zero,
	Platform = "PC",
}

local DefaultRaycastParams = RaycastParams.new()
DefaultRaycastParams.FilterType = Enum.RaycastFilterType.Include
DefaultRaycastParams.FilterDescendantsInstances = { Workspace }

local ClickedSignal = Signal.New()
local ReleasedSignal = Signal.New()
local PlatformChangedSignal = Signal.New()

local IsStarted = false

local PlatformNames = {
	[Enum.UserInputType.Keyboard] = "PC",
	[Enum.UserInputType.MouseWheel] = "PC",
	[Enum.UserInputType.MouseMovement] = "PC",
	[Enum.UserInputType.MouseButton1] = "PC",
	[Enum.UserInputType.Touch] = "Mobile",
	[Enum.UserInputType.Gamepad1] = "Console",
	[Enum.UserInputType.Gamepad2] = "Console",
	[Enum.UserInputType.Gamepad3] = "Console",
	[Enum.UserInputType.Gamepad4] = "Console",
}

local function GetCamera()
	return Workspace.CurrentCamera
end

local function ResolvePlatform()
	return PlatformNames[UserInputService:GetLastInputType()] or "PC"
end

local function UpdatePlatform()
	local NewPlatform = ResolvePlatform()
	if NewPlatform == InputService.Platform then
		return
	end

	InputService.Platform = NewPlatform
	PlatformChangedSignal:Fire(NewPlatform)
end

local function UpdatePositionFromInput(InputObject)
	if not InputObject then
		return
	end

	InputService.Position = Vector2.new(InputObject.Position.X, InputObject.Position.Y)
end

local function UpdateSafeTouchPosition(InputObject, WasGameProcessed)
	if WasGameProcessed == true or not InputObject then
		return
	end

	InputService.SafePosition = Vector2.new(InputObject.Position.X, InputObject.Position.Y)
end

local function GetMouseDataInternal(CustomParams, CustomPosition)
	local Camera = GetCamera()
	if not Camera then
		return nil
	end

	local Position = CustomPosition or InputService.Position
	local Ray = Camera:ScreenPointToRay(Position.X, Position.Y, 1)
	return Workspace:Raycast(Ray.Origin, Ray.Direction * 100, CustomParams or DefaultRaycastParams)
end

local function FireClick(WasGameProcessed)
	local Result = GetMouseDataInternal()
	ClickedSignal:Fire(Result and Result.Instance or nil, WasGameProcessed == true)
end

function InputService.Start()
	if IsStarted then
		return
	end

	IsStarted = true
	InputService.Platform = ResolvePlatform()

	local LocalMouse = LocalPlayer:GetMouse()
	InputService.Position = Vector2.new(LocalMouse.X, LocalMouse.Y)
	InputService.SafePosition = InputService.Position

	UserInputService.LastInputTypeChanged:Connect(UpdatePlatform)

	UserInputService.InputBegan:Connect(function(InputObject, WasGameProcessed)
		if InputObject.UserInputType == Enum.UserInputType.MouseButton1 and InputObject.UserInputState == Enum.UserInputState.Begin then
			if WasGameProcessed == true then
				return
			end

			UpdatePositionFromInput(InputObject)
			FireClick(false)
			return
		end

		if InputObject.UserInputType == Enum.UserInputType.Gamepad1 and InputObject.KeyCode == Enum.KeyCode.ButtonR2 then
			if WasGameProcessed == true then
				return
			end

			FireClick(false)
			return
		end

		if InputObject.UserInputType == Enum.UserInputType.Touch then
			UpdatePositionFromInput(InputObject)
			UpdateSafeTouchPosition(InputObject, WasGameProcessed)
			FireClick(WasGameProcessed)
		end
	end)

	UserInputService.InputEnded:Connect(function(InputObject, WasGameProcessed)
		if InputObject.UserInputType == Enum.UserInputType.MouseButton1 and InputObject.UserInputState == Enum.UserInputState.End then
			ReleasedSignal:Fire()
			return
		end

		if InputObject.UserInputType == Enum.UserInputType.Gamepad1 then
			if InputObject.KeyCode == Enum.KeyCode.ButtonR2 or InputObject.KeyCode == Enum.KeyCode.ButtonA then
				ReleasedSignal:Fire()
				return
			end
		end

		if InputObject.UserInputType == Enum.UserInputType.Touch then
			UpdatePositionFromInput(InputObject)
			UpdateSafeTouchPosition(InputObject, WasGameProcessed)
			ReleasedSignal:Fire()
		end
	end)

	UserInputService.InputChanged:Connect(function(InputObject, WasGameProcessed)
		if InputObject.UserInputType == Enum.UserInputType.MouseMovement then
			UpdatePositionFromInput(InputObject)
			return
		end

		if InputObject.UserInputType == Enum.UserInputType.Touch then
			UpdatePositionFromInput(InputObject)
			UpdateSafeTouchPosition(InputObject, WasGameProcessed)
		end
	end)

	LocalMouse.Move:Connect(function()
		if GamepadService.GamepadCursorEnabled ~= true then
			return
		end

		InputService.Position = Vector2.new(LocalMouse.X, LocalMouse.Y)
	end)

	GamepadService:GetPropertyChangedSignal("GamepadCursorEnabled"):Connect(function()
		if GamepadService.GamepadCursorEnabled == true then
			return
		end

		local Camera = GetCamera()
		if not Camera then
			return
		end

		InputService.Position = Vector2.new(Camera.ViewportSize.X / 2, Camera.ViewportSize.Y / 3)
	end)
end

function InputService.GetMouseData(CustomParams, CustomPosition)
	InputService.Start()
	return GetMouseDataInternal(CustomParams, CustomPosition)
end

function InputService.GetHit(CustomParams, CustomPosition)
	local Result = InputService.GetMouseData(CustomParams, CustomPosition)
	return Result and Result.Instance or nil
end

function InputService.ControllerMoved(SelfOrPosition, MaybePosition)
	local Position = MaybePosition or SelfOrPosition
	if typeof(Position) ~= "Vector2" then
		return
	end

	InputService.Position = Position
end

InputService.Clicked = ClickedSignal
InputService.Released = ReleasedSignal
InputService.PlatformChanged = PlatformChangedSignal

InputService.Start()

return InputService
