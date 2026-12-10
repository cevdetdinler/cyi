-- ExpandIslandController.luau
-- Client half of the /expand-island developer command.
--
-- Forwards the chat line and NOTHING ELSE. It checks nothing: ExpandIslandService re-checks every
-- request, so firing the remote by hand gets exactly the same answer as typing the command.
--
-- The TextChatCommand instance is AUTHORED under TextChatService, matching the other debug commands.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local ExpandIslandController = {}

local IsStarted = false

-- Triggered hands over the whole typed line, alias included, so the argument is whatever follows the
-- first word. Split on whitespace rather than matching the alias, since the message arrives under
-- whichever alias was typed.
local function ParseArgument(Text)
	if type(Text) ~= "string" then
		return nil
	end

	local Argument = Text:match("^%s*%S+%s+(.*)$")
	if not Argument then
		return nil
	end

	Argument = Argument:match("^%s*(.-)%s*$")
	return Argument ~= "" and Argument or nil
end

function ExpandIslandController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Command = TextChatService:WaitForChild("ExpandIslandCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn("ExpandIslandController: TextChatService.ExpandIslandCommand is missing - "
				.. "/expand-island will do nothing.")
			return
		end

		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Remote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("ExpandIsland")

		Command.Triggered:Connect(function(_TextSource, UnfilteredText)
			Remote:FireServer(ParseArgument(UnfilteredText))
		end)

		-- /expand-all (v3.9.238): the whole island, every biome. Just /expand-island all under its own
		-- name - same remote, same server-side allow list. Authored instance, like the one above.
		local AllCommand = TextChatService:FindFirstChild("ExpandAllCommand")
		if AllCommand and AllCommand:IsA("TextChatCommand") then
			AllCommand.Triggered:Connect(function()
				Remote:FireServer("all")
			end)
		else
			warn("ExpandIslandController: TextChatService.ExpandAllCommand is missing - /expand-all will do nothing.")
		end

		-- /expand-mushroom (v3.9.286): every biome up to and including the Mystical Forest, Mega Mushroom
		-- plot included, Grasslands tree marked beaten. Same remote, same server-side allow list.
		local MushroomCommand = TextChatService:FindFirstChild("ExpandMushroomCommand")
		if MushroomCommand and MushroomCommand:IsA("TextChatCommand") then
			MushroomCommand.Triggered:Connect(function()
				Remote:FireServer("mushroom")
			end)
		else
			warn("ExpandIslandController: TextChatService.ExpandMushroomCommand is missing - /expand-mushroom will do nothing.")
		end

		-- /expand-autumn (v3.9.553) [Marc: "can you add an expand command that unlocks till the autumn mega tree like
		-- the mushroom one"]: every biome up to and including Autumn Heights, its Mega Tree plot included, the
		-- Grasslands tree and the Mega Mushroom marked beaten. Same remote, same server-side allow list.
		local AutumnCommand = TextChatService:FindFirstChild("ExpandAutumnCommand")
		if AutumnCommand and AutumnCommand:IsA("TextChatCommand") then
			AutumnCommand.Triggered:Connect(function()
				Remote:FireServer("autumn")
			end)
		else
			warn("ExpandIslandController: TextChatService.ExpandAutumnCommand is missing - /expand-autumn will do nothing.")
		end
	end)
end

return ExpandIslandController
