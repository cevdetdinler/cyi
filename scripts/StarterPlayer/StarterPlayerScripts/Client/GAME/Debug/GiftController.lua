-- GiftController.luau
-- Client half of the /gift developer command.
--
--   /gift <username> <PassName>        e.g. "/gift yerboiBanana DoubleMoney"
--   /gift <username> <PassName> off    takes it back again
--
-- It FORWARDS AND DECIDES NOTHING. Access, the player lookup, the pass lookup and the already-owned
-- check all live on the server, so firing the remote by hand gets exactly the same answer as typing
-- the command.
--
-- The TextChatCommand instance is AUTHORED under TextChatService, not created here, matching every
-- other debug command in this game.
--
-- API:
--   GiftController.Start()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local GiftController = {}

local IsStarted = false

-- "/gift yerboiBanana DoubleMoney" -> "yerboiBanana", "DoubleMoney"
--
-- THE USERNAME IS THE FIRST WORD AND THE PASS IS THE REST. Roblox usernames cannot contain spaces,
-- so splitting on the first gap is unambiguous - and it leaves the remainder free, which matters
-- because someone will type "/gift someone double money". The server strips whitespace before
-- matching the pass name, so that resolves to DoubleMoney.
local function ParseArguments(Text)
	if type(Text) ~= "string" then
		return nil, nil
	end

	-- Everything after the command word itself.
	local Argument = Text:match("^%s*%S+%s+(.*)$")
	if not Argument then
		return nil, nil
	end

	Argument = Argument:match("^%s*(.-)%s*$")
	if Argument == "" then
		return nil, nil
	end

	local TargetName, PassName = Argument:match("^(%S+)%s+(.+)$")
	if not TargetName then
		-- A username and no pass. Forwarded anyway so the server answers with the usage line rather
		-- than the command silently doing nothing.
		return Argument, nil, false
	end

	-- A TRAILING off/remove/revoke TAKES IT BACK.
	--
	-- Detected BEFORE the pass name is handed on, because the server strips whitespace to match the
	-- name - "DoubleMoney off" would otherwise become "doublemoneyoff" and match nothing.
	--
	-- Worth having on a command that hands out paid product permanently: without it the only way to
	-- undo a mistyped gift is /reset-data, which wipes the recipient's whole profile.
	local Revoke = false
	local Head, Tail = PassName:match("^(.-)%s+(%S+)$")
	if Head then
		local Word = Tail:lower()
		if Word == "off" or Word == "remove" or Word == "revoke" then
			PassName = Head
			Revoke = true
		end
	end

	return TargetName, PassName, Revoke
end

function GiftController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Command = TextChatService:WaitForChild("GiftCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn("GiftController: TextChatService.GiftCommand is missing - /gift will do nothing.")
			return
		end

		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Remote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("Gift")

		Command.Triggered:Connect(function(_TextSource, UnfilteredText)
			local TargetName, PassName, Revoke = ParseArguments(UnfilteredText)
			Remote:FireServer(TargetName, PassName, Revoke)
		end)
	end)
end

return GiftController
