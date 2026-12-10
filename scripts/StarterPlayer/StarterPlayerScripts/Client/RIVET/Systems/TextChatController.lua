-- TextChatController.lua
-- Small client text chat tweaks used by RIVET bootstrap.
--
-- API:
--   local TextChatController = require(Client.RIVET.Systems.TextChatController)
--   TextChatController.Start()
--
-- NOTES:
--   Right now this only suppresses the default "now in team" system message text.

local TextChatService = game:GetService("TextChatService")

local TextChatController = {}

local IsStarted = false

function TextChatController.Start()
	if IsStarted then
		return
	end

	IsStarted = true

	TextChatService.OnIncomingMessage = function(Message)
		if Message.Metadata ~= "Roblox.Team.Success.NowInTeam" then
			return nil
		end

		local Properties = Instance.new("TextChatMessageProperties")
		Properties.Text = " "
		return Properties
	end
end

return TextChatController
