local module = {}

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Modules = ReplicatedStorage:WaitForChild("Modules")
local Client = Modules:WaitForChild("Client")


local Input = require(Client:WaitForChild("Input"))
local Images = require(script:WaitForChild("Images"))

local function IsXbox()
	return UserInputService:GetStringForKeyCode(Enum.KeyCode.ButtonA) == "ButtonA"
end

function module.GetConsolePromptImage()
	return IsXbox() and Images.Xbox[Enum.KeyCode.ButtonX] or Images.Playstation[Enum.KeyCode.ButtonX]
end

local ImageUnbound = Instance.new("BindableEvent")
module.ImageUnbound =  ImageUnbound.Event

local ClickImage = "rbxassetid://16751884359"

function module.BindImageToKeybind(Image:ImageLabel,Keybinds,ShowClick)
	local function Upd()
		local Platform = Input.Platform
		if Platform == "Mobile" then
			if ShowClick then
				Image.Visible = true
				Image.Image = ClickImage
			else
				Image.Visible = false
			end
			return
		else
			local Found = false
			if Platform == "PC" then
				for _,v in pairs(Keybinds) do
					if Images.Keyboard[v] then
						Image.Image = Images.Keyboard[v]
						Found = true
						break
					end
				end
			elseif Platform == "Console" then
				local Platform = IsXbox() and "Xbox" or "Playstation"
				for _,v in pairs(Keybinds) do
					if Images[Platform][v] then
						Image.Image = Images[Platform][v]
						Found = true
						break
					end
				end
			end
			
			if Found then
				Image.Visible = true
			else
				Image.Visible = false
			end
		end
	end
	
	
	local C1,C2
	
	local function Clean()
		C1:Disconnect()
		C2:Disconnect()
	end
	
	C2 = module.ImageUnbound:Connect(function(Unbound)
		if Unbound == Image then
			Clean()
		end
	end)
	C1 = Input.PlatformChanged:Connect(Upd)
	Image.Destroying:Connect(function()
		Clean()
	end)
	Upd()
end

function module.UnbindImage(Image)
	ImageUnbound:Fire(Image)
end


return module
