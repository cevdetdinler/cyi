-- GiveItemController.luau
-- Client half of the /give developer command.
--
-- It FORWARDS AND DECIDES NOTHING. Access, the item lookup and the amount clamp all live on the
-- server, so firing the remote by hand gets exactly the same answer as typing the command.
--
-- API:
--   GiveItemController.Start()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local GiveItemController = {}

local IsStarted = false

-- "/give Rocket_Barrel 5" -> "Rocket_Barrel", 5
--
-- The amount is optional and the NAME may contain spaces, so the trailing number is taken only when
-- the last word is entirely digits - otherwise "/give rocket barrel" would lose its second word.
local function ParseArguments(Text)
	if type(Text) ~= "string" then
		return nil, nil
	end

	local Argument = Text:match("^%s*%S+%s+(.*)$")
	if not Argument then
		return nil, nil
	end

	Argument = Argument:match("^%s*(.-)%s*$")
	if Argument == "" then
		return nil, nil
	end

	local Name, Trailing = Argument:match("^(.-)%s+(%d+)$")
	if Name then
		return Name, tonumber(Trailing)
	end

	return Argument, nil
end

function GiveItemController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Command = TextChatService:WaitForChild("GiveItemCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn("GiveItemController: TextChatService.GiveItemCommand is missing - /give will do nothing.")
			return
		end

		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Remote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("GiveItem")

		Command.Triggered:Connect(function(_TextSource, UnfilteredText)
			local Name, Amount = ParseArguments(UnfilteredText)
			Remote:FireServer(Name, Amount)
		end)
	end)
end

return GiveItemController
