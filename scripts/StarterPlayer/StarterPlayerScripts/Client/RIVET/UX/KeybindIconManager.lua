-- KeybindIconManager.lua
-- Binds UI image labels to the best icon for the local platform and key list.
--
-- API:
--   local KeybindIconManager = require(Client.RIVET.UX.KeybindIconManager)
--   KeybindIconManager.Start()
--   KeybindIconManager.GetConsolePromptImage() -> assetId?
--   KeybindIconManager.BindImageToKeybind(ImageLabel, { Enum.KeyCode.E, ... }, ShowTouchClick?)
--   KeybindIconManager.UnbindImage(ImageLabel)
--   KeybindIconManager.ImageUnbound:Connect(function(ImageLabel) end)
--
-- NOTES:
--   This is RIVET's replacement for OldCode.Keybinder.
--   Keyboard / Xbox / PlayStation icon mapping data lives in Shared.RIVET.UX.KeybindIconMapping.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Signal = require(script.Parent.Parent:WaitForChild("Core"):WaitForChild("Signal"))
local InputService = require(script.Parent.Parent:WaitForChild("Input"):WaitForChild("InputService"))
local KeybindIconMapping = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("KeybindIconMapping"))

local UnboundSignal = Signal.New()

local KeybindIconManager = {
	ImageUnbound = UnboundSignal,
}

local ClickImage = "rbxassetid://16751884359"
local BoundImages = {}

local function IsXbox()
	return UserInputService:GetStringForKeyCode(Enum.KeyCode.ButtonA) == "ButtonA"
end

local function DisconnectConnection(Connection)
	if Connection and Connection.Connected then
		Connection:Disconnect()
	end
end

local function CleanupImage(Image)
	local Binding = BoundImages[Image]
	if not Binding then
		return
	end

	DisconnectConnection(Binding.PlatformConnection)
	DisconnectConnection(Binding.DestroyConnection)
	BoundImages[Image] = nil
end

local function ResolveImageForKeybinds(Keybinds)
	local Platform = InputService.Platform

	if Platform == "PC" then
		for _, KeyCode in ipairs(Keybinds) do
			local Image = KeybindIconMapping.Keyboard[KeyCode]
			if Image then
				return Image
			end
		end
		return nil
	end

	if Platform == "Console" then
		local ConsoleMapping = IsXbox() and KeybindIconMapping.Xbox or KeybindIconMapping.Playstation
		for _, KeyCode in ipairs(Keybinds) do
			local Image = ConsoleMapping[KeyCode]
			if Image then
				return Image
			end
		end
	end

	return nil
end

function KeybindIconManager.Start()
	InputService.Start()
	return true
end

function KeybindIconManager.GetConsolePromptImage()
	local ConsoleMapping = IsXbox() and KeybindIconMapping.Xbox or KeybindIconMapping.Playstation
	return ConsoleMapping[Enum.KeyCode.ButtonX]
end

function KeybindIconManager.BindImageToKeybind(Image, Keybinds, ShowTouchClick)
	if typeof(Image) ~= "Instance" then
		return
	end
	if not Image:IsA("ImageLabel") and not Image:IsA("ImageButton") then
		return
	end
	if typeof(Keybinds) == "EnumItem" then
		Keybinds = { Keybinds }
	end
	if type(Keybinds) ~= "table" then
		return
	end

	KeybindIconManager.UnbindImage(Image)

	local function UpdateImage()
		if InputService.Platform == "Mobile" then
			if ShowTouchClick == true then
				Image.Visible = true
				Image.Image = ClickImage
			else
				Image.Visible = false
			end
			return
		end

		local ResolvedImage = ResolveImageForKeybinds(Keybinds)
		if ResolvedImage then
			Image.Visible = true
			Image.Image = ResolvedImage
			return
		end

		Image.Visible = false
	end

	local PlatformConnection = InputService.PlatformChanged:Connect(UpdateImage)
	local DestroyConnection = Image.Destroying:Connect(function()
		CleanupImage(Image)
	end)

	BoundImages[Image] = {
		PlatformConnection = PlatformConnection,
		DestroyConnection = DestroyConnection,
	}

	UpdateImage()
end

function KeybindIconManager.UnbindImage(Image)
	local WasBound = BoundImages[Image] ~= nil
	CleanupImage(Image)
	if WasBound then
		UnboundSignal:Fire(Image)
	end
end

return KeybindIconManager
