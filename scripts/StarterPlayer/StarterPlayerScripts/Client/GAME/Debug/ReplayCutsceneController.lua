-- ReplayCutsceneController.luau
-- /cutscene - replays the Mega Tree white-void cutscene on demand.
-- /cutscene mushroom - replays the Mega Mushroom's Spore Bloom -> Path to Autumn scene (v3.9.283). It
-- needs the Mega Mushroom tile (3,13) on your island; it does not hide the real tree or grant anything.
-- /mushroom-cutscene (or /mushroom) - the same scene on its own command (v3.9.285).
-- /mushroom-cutscene <boss biome> - that biome's boss scene (v3.9.290), e.g. /mushroom-cutscene mystical
-- forest. For checking a new biome's reveal before its boss has ever been beaten.
--
-- NO REMOTE, AND THAT IS DELIBERATE.
--
-- Every other debug command here round-trips to a service because it MUTATES SERVER STATE: /reset-data
-- wipes a profile, /expand-island grants seventy plots, /spawn-powerups creates instances. Those have
-- to be checked somewhere a modified client cannot reach.
--
-- This one plays a local animation. It grants nothing, saves nothing and touches nobody else's game -
-- the void is a client-created folder and the lighting is per-client already. A remote would exist
-- purely so that the round trip could hand the request straight back, and the mainstay rule about
-- never creating remotes at runtime is satisfied most cleanly by not needing one.
--
-- The access check is therefore local too. That is honest rather than lax: the worst a bypass buys is
-- twenty-four seconds of watching a cutscene you could already watch by felling a tree.
--
-- The TextChatCommand instance is AUTHORED under TextChatService, matching the other debug commands.
--
-- API:
--   ReplayCutsceneController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextChatService = game:GetService("TextChatService")

local ClientRoot = script.Parent.Parent.Parent
local Shared = ReplicatedStorage:WaitForChild("Shared")

local SpawnPowerupsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("SpawnPowerupsConfig"))
local BiomeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BiomeConfig"))
local MegaTreeCutscene = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Effects"):WaitForChild("MegaTreeCutscene"))
local MushroomCutscene = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Effects"):WaitForChild("MushroomCutscene"))

local ReplayCutsceneController = {}

local IsStarted = false
local CommandName = "ReplayCutsceneCommand"
local MushroomCommandName = "MushroomCutsceneCommand"

-- Reuses the powerup command's allow list rather than adding a second one to keep in step, exactly as
-- ExpandIslandService does. Both are developer commands and should reach the same people.
local function IsAllowed()
	if SpawnPowerupsConfig.StudioAlwaysAllowed ~= false and RunService:IsStudio() then
		return true
	end

	local Allowed = SpawnPowerupsConfig.AllowedUserIds
	if type(Allowed) == "table" and table.find(Allowed, Players.LocalPlayer.UserId) then
		return true
	end

	return false
end

-- Never two at once: both freeze the player and own the camera.
local function AnyPlaying()
	return MegaTreeCutscene.IsPlaying() or MushroomCutscene.IsPlaying()
end

-- "mystical forest" -> "Mystical Forest", matched against BiomeConfig.Order case-insensitively.
-- Nil text -> nil, which the cutscene reads as its DefaultBossBiome.
local function ResolveBiome(Text)
	if type(Text) ~= "string" or Text == "" then
		return nil, true
	end
	for _, Name in ipairs(BiomeConfig.Order or {}) do
		if Name:lower() == Text:lower() then
			return Name, true
		end
	end
	return nil, false
end

-- No OnHide/OnFinished: the real tree stays where it is and no fireworks are owed.
local function PlayMushroom(BiomeText)
	local Biome, Known = ResolveBiome(BiomeText)
	if not Known then
		warn(string.format("ReplayCutsceneController: no biome called %q (see BiomeConfig.Order).", BiomeText))
		return
	end

	-- ONLY BOSSES THAT ACTUALLY PLAY THIS SCENE. Marc (v3.9.290): "keep the first mega tree's cutscene
	-- same tho, just change from mushroom and onwards" - the Grasslands tree keeps the white void, so a
	-- preview of it in the mushroom scene would show something no player will ever see. /cutscene
	-- previews the void.
	if Biome then
		local Kind = (BiomeConfig.MegaTreeCutscenes or {})[Biome]
		if not (BiomeConfig.MegaTreePlots or {})[Biome] then
			warn(string.format("ReplayCutsceneController: %s has no Mega Tree boss.", Biome))
			return
		end
		if Kind ~= "Mushroom" then
			warn(string.format("ReplayCutsceneController: %s's boss plays %s, not this scene - use /cutscene for it.",
				Biome, Kind and ("the " .. tostring(Kind) .. " cutscene") or "the white-void cutscene"))
			return
		end
	end

	if not MushroomCutscene.Play(Biome) then
		local Name = Biome or "Mystical Forest"
		warn(string.format("ReplayCutsceneController: the %s boss cutscene needs that boss's tile (%s) on your island.",
			Name, tostring((BiomeConfig.MegaTreePlots or {})[Name])))
	end
end

-- Everything after the first word, trimmed: "/mushroom-cutscene mystical forest" -> "mystical forest".
local function ArgumentOf(Text)
	local Rest = tostring(Text or ""):match("^%s*%S+%s+(.-)%s*$")
	return Rest ~= "" and Rest or nil
end

function ReplayCutsceneController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Command = TextChatService:WaitForChild(CommandName, 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn(string.format("ReplayCutsceneController: TextChatService.%s is missing - "
				.. "/cutscene will do nothing.", CommandName))
			return
		end

		Command.Triggered:Connect(function(_TextSource, Text)
			if not IsAllowed() then
				return
			end

			if AnyPlaying() then
				return
			end

			local Argument = string.lower(string.match(tostring(Text or ""), "^%S+%s+(%S+)") or "")
			if Argument == "mushroom" then
				PlayMushroom()
				return
			end

			-- No arguments and no OnWhite: a replay has no tree to hide, so the entry wash is the same
			-- one a kill plays with nothing hooked to its peak.
			MegaTreeCutscene.Play(nil)
		end)
	end)

	-- Its own command, its own wait: a missing instance silences only this one.
	task.spawn(function()
		local Command = TextChatService:WaitForChild(MushroomCommandName, 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn(string.format("ReplayCutsceneController: TextChatService.%s is missing - "
				.. "/mushroom-cutscene will do nothing.", MushroomCommandName))
			return
		end

		Command.Triggered:Connect(function(_TextSource, Text)
			if not IsAllowed() or AnyPlaying() then
				return
			end
			PlayMushroom(ArgumentOf(Text))
		end)
	end)
end

return ReplayCutsceneController
