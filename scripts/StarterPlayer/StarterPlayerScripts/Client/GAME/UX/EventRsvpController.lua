-- EventRsvpController.luau
-- Asks players, once per session, to RSVP to the game's next Roblox event - Roblox's own "Notify me"
-- prompt, so everyone who accepts gets a notification when the event goes live (v3.9.253, Marc:
-- "how can we promote this to our playerbase currently in the live" -> "do 1").
--
-- WHICH EVENT: asked, not hardcoded. SocialService:GetUpcomingExperienceEventsAsync lists this
-- universe's upcoming events soonest-first, so a future event is picked up with no code change.
-- FallbackEventId is used only if that call fails.
--
-- WHO: players whose RsvpStatus is None - never answered. Going is done; NotGoing said no, and asking
-- again every session would be nagging. At most ONE prompt per session.
--
-- WHEN: a calm moment - the loading screen is gone, the TUTORIAL IS FINISHED (a new player's first
-- minutes are not the time), FirstPromptDelay has passed, and no menu is open.
--
-- LIMITS (Roblox's): these calls are CLIENT-ONLY; they only work for events in THIS universe that have
-- NOT STARTED (so this goes quiet by itself once the event begins); the ids are strings; and the prompt
-- has been reported as "not yet enabled" on some mobile devices. Every call is pcall'd, so any of that
-- simply means no prompt.
--
-- MIRRORED INTO CYI - TESTING in v3.9.266 from the live-only hotfix, so publishing from testing keeps it.
-- In testing's own universe there are no events, so it does nothing here - harmlessly.
--
-- API:
--   EventRsvpController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SocialService = game:GetService("SocialService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local TutorialConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("TutorialConfig"))

local ClientRoot = script.Parent.Parent.Parent
local PlayerDataClient = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("PlayerDataClient"))
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))

local EventRsvpController = {}

-- TUNING
EventRsvpController.Enabled = true
EventRsvpController.FirstPromptDelay = 60 -- seconds of normal play after the tutorial/loading screen
EventRsvpController.MenuWaitSeconds = 300 -- give up for this session if a menu stays open this long
-- "FIRST Update - Craft Your Island!" (roblox.com/events/2938806418104517208). A STRING - event ids are
-- 64-bit and lose precision as Lua numbers.
EventRsvpController.FallbackEventId = "2938806418104517208"

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local function RsvpNone()
	local Ok, Value = pcall(function()
		return Enum.RsvpStatus.None
	end)
	return Ok and Value or nil
end

local function TutorialDone()
	if TutorialConfig.Enabled == false then
		return true
	end
	local Ok, Step = pcall(PlayerDataClient.Get, TutorialConfig.DataKey or "TutorialStep")
	Step = Ok and tonumber(Step) or nil
	if not Step then
		return false -- not replicated yet: not known to be done
	end
	return Step >= TutorialConfig.StepCount()
end

-- The event to ask about and whether this player has ever answered it. nil when there is nothing to do.
local function PickEvent()
	local None = RsvpNone()
	if not None then
		return nil
	end

	local Ok, Events = pcall(function()
		return SocialService:GetUpcomingExperienceEventsAsync()
	end)
	if Ok and type(Events) == "table" then
		-- Soonest first; the first one this player has never answered.
		for _, Event in ipairs(Events) do
			-- Field names as measured on the live universe: Id, UserRsvpStatus, HasStarted, HasEnded.
			local Id = Event.Id or Event.EventId
			if Id and Event.UserRsvpStatus == None and not Event.HasStarted and not Event.HasEnded then
				return tostring(Id)
			end
		end
		return nil
	end

	-- The listing failed (mobile, or an API hiccup): ask about the configured event directly.
	local Id = EventRsvpController.FallbackEventId
	if type(Id) ~= "string" or Id == "" then
		return nil
	end
	local StatusOk, Status = pcall(function()
		return SocialService:GetEventRsvpStatusAsync(Id)
	end)
	if StatusOk and Status == None then
		return Id
	end
	return nil
end

local function Run()
	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

	-- 1. Past the loading screen (IntroRunner destroys GameIntro when it is done).
	while PlayerGui:FindFirstChild("GameIntro") do
		task.wait(1)
	end

	-- 2. Past the tutorial. Checked slowly: a new player can be in it for a good while.
	while not TutorialDone() do
		task.wait(5)
		if not LocalPlayer.Parent then
			return
		end
	end

	-- 3. A minute of ordinary play.
	task.wait(tonumber(EventRsvpController.FirstPromptDelay) or 60)

	-- 4. Not on top of a menu they are using.
	local Deadline = os.clock() + (tonumber(EventRsvpController.MenuWaitSeconds) or 300)
	while MenuController.CurrentUI ~= nil and os.clock() < Deadline do
		task.wait(2)
	end
	if MenuController.CurrentUI ~= nil or not LocalPlayer.Parent then
		return
	end

	local EventId = PickEvent()
	if not EventId then
		return
	end

	pcall(function()
		SocialService:PromptRsvpToEventAsync(EventId)
	end)
end

function EventRsvpController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if EventRsvpController.Enabled == false then
		return
	end

	task.spawn(function()
		local Ok, Err = pcall(Run)
		if not Ok then
			warn("[EventRsvpController] " .. tostring(Err))
		end
	end)
end

return EventRsvpController
