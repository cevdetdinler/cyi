-- ResetDataConfig.lua
-- Tuning for the /reset-data developer command.
--
-- The command wipes the caller's profile back to PlayerDataTemplate.Template and then rebuilds their
-- island and workers IN PLACE - no kick, no teleport, no rejoin. See Server.GAME.Debug.ResetDataService.
--
-- THIS IS A DEVELOPER TOOL AND IT IS DESTRUCTIVE. It clears the whole profile, RobuxSpent and
-- Starterpacks included, which is why it is gated rather than shipped open. Widen AllowedUserIds
-- deliberately, never "for testing".

local ResetDataConfig = {}

-- Master switch. False makes the server refuse every request, including in Studio.
ResetDataConfig.Enabled = true

-- ACCESS
-- A Studio playtest is always the developer's own session, so it is allowed by default - that is the
-- case this command exists for. On a live server only these UserIds can run it.
ResetDataConfig.StudioAlwaysAllowed = true
ResetDataConfig.AllowedUserIds = {
	441560575, -- yerboiBanana
	123808660, -- BoxBloxes
	4062263585  -- Vector3
	
}

-- THE COMMAND ITSELF
-- These must match TextChatService.ResetDataCommand, which is an AUTHORED instance rather than one
-- built at runtime. Changing an alias here does not move the instance; change both.
ResetDataConfig.PrimaryAlias = "/reset-data"
ResetDataConfig.SecondaryAlias = "/resetdata"

-- Guards against a held key or a double-send re-entering the sequence while the island is still being
-- torn down. Generous, because a reset is never something you want twice in a row by accident.
ResetDataConfig.DebounceSeconds = 3

-- FEEDBACK (ToastsService)
ResetDataConfig.ToastMessage = "Data reset - fresh island"
ResetDataConfig.ToastDeniedMessage = "You can't use that command"
ResetDataConfig.ToastSeconds = 3
ResetDataConfig.ToastColor = Color3.fromRGB(255, 206, 76)
ResetDataConfig.ToastDeniedColor = Color3.fromRGB(255, 75, 78)

-- Printed server-side on every accepted reset. A wipe that cannot be explained afterwards is worse
-- than one that can, and this is the only record that it happened.
ResetDataConfig.LogToOutput = true

return ResetDataConfig
