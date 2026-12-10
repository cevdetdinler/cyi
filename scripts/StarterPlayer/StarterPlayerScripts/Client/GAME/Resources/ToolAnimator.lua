-- ToolAnimator.luau
-- Plays the local player's tool animations for the resource system: a looping Idle while a tool is
-- held, and a one-shot Swing on each hit. Animation ids come from ResourceNodeCatalog.ToolAnimations
-- (keyed by tool name). Playing on the LOCAL character replicates the animation to every other
-- client. Reuses RIVET's AnimationTrackCache for per-Animator track caching + respawn cleanup.
--
-- API:
--   ToolAnimator.Start()
--   ToolAnimator.SetHeldTool(ToolName | nil)   -- start/stop the held-tool idle (idempotent per tool)
--   ToolAnimator.GetHeldTool() -> ToolName | nil -- which tool is currently held, if any
--   ToolAnimator.PlaySwing(ToolName)           -- play the tool's swing once

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")

local AnimationTrackCache = require(Shared:WaitForChild("RIVET"):WaitForChild("Animation"):WaitForChild("AnimationTrackCache"))
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))

local ToolAnimator = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

-- Idle stays under the swing so the hold pose resumes when a swing ends.
local IDLE_PRIORITY = Enum.AnimationPriority.Action
local SWING_PRIORITY = Enum.AnimationPriority.Action2
local IDLE_FADE = 0.2
local SWING_FADE = 0.1

local AnimationObjects = {} -- animId -> Animation instance (reused across characters)
local CurrentTool = nil
local CurrentIdleTrack = nil

local function GetAnimationObject(AnimationId)
	if AnimationId == nil or AnimationId == "" then
		return nil
	end

	local Existing = AnimationObjects[AnimationId]
	if Existing then
		return Existing
	end

	local Animation = Instance.new("Animation")
	Animation.AnimationId = AnimationId
	AnimationObjects[AnimationId] = Animation
	return Animation
end

local function GetAnimator()
	local Character = LocalPlayer.Character
	local Humanoid = Character and Character:FindFirstChildOfClass("Humanoid")
	return Humanoid and Humanoid:FindFirstChildOfClass("Animator")
end

local function GetToolAnimationId(ToolName, Kind)
	local Entry = ToolName and ResourceNodeCatalog.ToolAnimations[ToolName]
	return Entry and Entry[Kind] or nil
end

local function StopIdle()
	if CurrentIdleTrack then
		pcall(function()
			CurrentIdleTrack:Stop(IDLE_FADE)
		end)
		CurrentIdleTrack = nil
	end
end

local function PlayIdle(ToolName)
	local Animation = GetAnimationObject(GetToolAnimationId(ToolName, "Idle"))
	local Animator = GetAnimator()
	if not Animation or not Animator then
		return
	end

	local Track = AnimationTrackCache.Get(Animator, Animation)
	Track.Priority = IDLE_PRIORITY
	Track.Looped = true
	Track:Play(IDLE_FADE)
	CurrentIdleTrack = Track
end

function ToolAnimator.SetHeldTool(ToolName)
	if ToolName == CurrentTool then
		return
	end

	StopIdle()
	CurrentTool = ToolName

	if ToolName then
		PlayIdle(ToolName)
	end
end

function ToolAnimator.GetHeldTool()
	return CurrentTool
end

-- Which swing each tool plays next, when it has more than one. Kept per tool so switching between
-- an axe and a pickaxe does not make either resume mid-sequence.
local SwingIndex = {}

-- A tool can declare EITHER a single Swing or a list of Swings played in turn. The pickaxe arcs right
-- then left, so replaying one motion would read as the same swing twice; the axe has one swing and is
-- unaffected by any of this.
local function GetSwingAnimationId(ToolName)
	local Entry = ResourceNodeCatalog.ToolAnimations[ToolName]
	if not Entry then
		return nil
	end

	local Swings = Entry.Swings
	if type(Swings) == "table" and #Swings > 0 then
		local Next = (SwingIndex[ToolName] or 0) % #Swings + 1
		SwingIndex[ToolName] = Next
		return Swings[Next]
	end

	return GetToolAnimationId(ToolName, "Swing")
end

function ToolAnimator.PlaySwing(ToolName)
	local Animation = GetAnimationObject(GetSwingAnimationId(ToolName))
	local Animator = GetAnimator()
	if not Animation or not Animator then
		return
	end

	-- AnimationTrackCache hands back the SAME track every call, and :Play() on a track that is already
	-- playing is a no-op. Chops land faster than the swing's length (client debounce is 0.45s), so
	-- without an explicit rewind the 2nd and later swings in a burst silently did nothing and the arm
	-- just held mid-swing. Stop(0) rewinds the cached track so every chop gets its own swing.
	local Track = AnimationTrackCache.Get(Animator, Animation)
	Track.Priority = SWING_PRIORITY
	Track.Looped = false

	if Track.IsPlaying then
		Track:Stop(0)
	end

	Track:Play(SWING_FADE)
end

function ToolAnimator.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	-- A fresh character has a new Animator (old tracks were auto-cleaned). Re-apply the held idle.
	LocalPlayer.CharacterAdded:Connect(function(Character)
		task.spawn(function()
			local Humanoid = Character:WaitForChild("Humanoid", 10)
			if Humanoid then
				Humanoid:WaitForChild("Animator", 10)
			end

			CurrentIdleTrack = nil -- old track belonged to the previous Animator
			if CurrentTool then
				PlayIdle(CurrentTool)
			end
		end)
	end)

	-- ANIMATION WATCHDOG - a diagnostic, not a fix.
	--
	-- The live error list carries ~979 of "AnimationTrack limit of 64 tracks exceeded" on players'
	-- characters. MEASURED: that limit counts tracks PLAYING AT ONCE - 70 loaded-and-stopped tracks
	-- raised nothing, 70 playing raised it at exactly 64. The animations named in those warnings are
	-- the VICTIMS (the default jump and avatar-pack walk/idle failing to start); whatever filled the 64
	-- slots started successfully earlier and is not in that list at all.
	--
	-- Every client and server path that animates a player was read and none could stack playing
	-- tracks, and the obvious triggers did not reproduce in Studio. So this names it from live play
	-- instead: once per session, if 40+ tracks are playing on the local character, it warns with the
	-- busiest animation ids and where each Animation instance lives. A client warn reaches the Creator
	-- Hub error list exactly as the original warning did, so no remote is needed.
	--
	-- Remove once the culprit is found.
	task.spawn(function()
		local Reported = false
		while not Reported do
			task.wait(10)
			local Animator = GetAnimator()
			local Ok, Tracks = pcall(function()
				return Animator and Animator:GetPlayingAnimationTracks() or {}
			end)
			if Ok and #Tracks >= 40 then
				Reported = true
				local Counts, Where = {}, {}
				for _, Track in ipairs(Tracks) do
					local Animation = Track.Animation
					local Id = Animation and Animation.AnimationId or "?"
					Counts[Id] = (Counts[Id] or 0) + 1
					if not Where[Id] then
						Where[Id] = (Animation and Animation.Parent) and Animation:GetFullName() or ("unparented '" .. Track.Name .. "'")
					end
				end
				local Rows = {}
				for Id, N in pairs(Counts) do
					Rows[#Rows + 1] = { Id, N }
				end
				table.sort(Rows, function(A, B)
					return A[2] > B[2]
				end)
				local Parts = {}
				for Index = 1, math.min(5, #Rows) do
					Parts[#Parts + 1] = string.format("x%d %s (%s)", Rows[Index][2], Rows[Index][1], Where[Rows[Index][1]])
				end
				warn(string.format("[AnimWatch] %d animation tracks playing on the local character: %s",
					#Tracks, table.concat(Parts, " | ")))
			end
		end
	end)
end

return ToolAnimator
