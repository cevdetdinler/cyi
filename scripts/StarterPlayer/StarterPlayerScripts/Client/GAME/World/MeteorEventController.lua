-- MeteorEventController.luau
-- The Meteor Shower's bar, banner, sky and impact sound.
--
-- THE BAR IS PERSONAL. It shows YOUR collected count, not a server total - the server sends each
-- client only its own number. That is the visible difference between this event and the Magic Mega
-- Tree, whose bar is the same for everybody.
--
-- API:
--   MeteorEventController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MeteorEventConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MeteorEventConfig"))
local ServerClock = require(Shared:WaitForChild("GAME"):WaitForChild("Time"):WaitForChild("ServerClock"))

local ClientRoot = script.Parent.Parent.Parent
local RewardsController = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Progression"):WaitForChild("RewardsController"))
local BannerQueue = require(ClientRoot:WaitForChild("GAME"):WaitForChild("UI"):WaitForChild("BannerQueue"))
local UiSfx = require(Shared:WaitForChild("UiSfx"))

local MeteorEventController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Collected, Target = nil, nil
local IsActive = false
local EndsAt = nil

local Bar, BarFill, BarLabel = nil, nil, nil
local BarTimer, BarSubtext = nil, nil
local BarHome, BarAway = nil, nil
local BarShown = nil
local BarTween = nil
local WindowStartedAt = nil

-- The lighthouse owns Lighting. Resolved lazily, like the Magic event's, because it is a sibling
-- controller and requiring it at the top of the file risks start-order trouble for no benefit.
local CachedLighthouse = nil
local SavedSkyMode = nil

local function GetLighthouse()
	if CachedLighthouse == nil then
		local World = ClientRoot:FindFirstChild("GAME")
		World = World and World:FindFirstChild("World")
		local Module = World and World:FindFirstChild("LighthouseController")
		CachedLighthouse = Module and require(Module) or false
	end
	return CachedLighthouse or nil
end

local function SetEventSky(On)
	local Lighthouse = GetLighthouse()
	if not Lighthouse or not Lighthouse.Apply then
		return
	end

	if On then
		-- Captured BEFORE the swap so whatever the player had - night, day - is what comes back.
		SavedSkyMode = Lighthouse.GetMode and Lighthouse.GetMode() or nil

		-- The MeteorShower preset may not exist yet: the sky asset has not been imported. Applying an
		-- unknown preset would either error or blank the sky, so it is skipped until it is there and
		-- the rest of the event runs regardless.
		local Ok = pcall(function()
			Lighthouse.Apply(MeteorEventConfig.SkyPresetName)
		end)
		if not Ok then
			warn(string.format("[MeteorEvent] sky preset %q not found - skipped",
				tostring(MeteorEventConfig.SkyPresetName)))
		end
	else
		pcall(function()
			Lighthouse.Apply(SavedSkyMode or "Day")
		end)
		SavedSkyMode = nil
	end
end

local function PlayImpact(Position)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(MeteorEventConfig.ImpactSoundName or "Meteor_impact", true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	-- Hung on a throwaway part at the impact point, so it falls off with distance - a meteor landing
	-- on the far side of your island should not be as loud as one at your feet.
	local Anchor = Instance.new("Part")
	Anchor.Name = "_MeteorImpact"
	Anchor.Anchored = true
	Anchor.CanCollide = false
	Anchor.CanQuery = false
	Anchor.CanTouch = false
	Anchor.Transparency = 1
	Anchor.Size = Vector3.one
	Anchor.CFrame = CFrame.new(Position)
	Anchor.Parent = workspace

	local Sound = Template:Clone()
	-- Authored at 0.20, which is inaudible next to everything else going on.
	Sound.Volume = tonumber(MeteorEventConfig.ImpactVolume) or 0.7
	Sound.RollOffMinDistance = tonumber(MeteorEventConfig.ImpactSoundMinDistance) or 20
	Sound.RollOffMaxDistance = tonumber(MeteorEventConfig.ImpactSoundMaxDistance) or 220
	Sound.Parent = Anchor
	Sound:Play()

	Debris:AddItem(Anchor, math.max(Sound.TimeLength, 4))
end

-- The burst at the moment of landing (v3.9.35).
--
-- THIS DID NOT EXIST. The Impact remote fired on every landing and only a SOUND came out of it, so a
-- meteor arrived with a noise and nothing to see - Marc's "should have landing effects but not
-- currently visible". The smoke on the ground model is the AFTERMATH and was working; the moment of
-- impact had no visual at all.
--
-- Built the way PlaceableRocketController builds its blast, from the same FX_Assets burst the rockets
-- use, so a meteor landing reads as the same world rather than an effect invented for one event.
local function PlayImpactVfx(Position)
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(MeteorEventConfig.ImpactVfxFolderName or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(MeteorEventConfig.ImpactVfxName or "SmallExplosion")
	if not Template then
		return
	end

	local Burst = Template:Clone()
	for _, Descendant in ipairs(Burst:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Descendant.Anchored = true
			Descendant.CanCollide = false
			Descendant.CanQuery = false
			Descendant.CanTouch = false
		end
	end
	if Burst:IsA("BasePart") then
		Burst.Anchored = true
		Burst.CanCollide = false
		Burst.CanQuery = false
		Burst.CanTouch = false
	end

	if Burst:IsA("Model") then
		Burst:PivotTo(CFrame.new(Position))
	elseif Burst:IsA("BasePart") then
		Burst.CFrame = CFrame.new(Position)
	end

	local Longest = 0
	for _, Descendant in ipairs(Burst:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			Descendant.Enabled = true
			Longest = math.max(Longest, Descendant.Lifetime.Max)
		end
	end

	Burst.Parent = workspace

	-- Emission stops before removal so the tail finishes rather than blinking out.
	task.delay(math.max(0.05, tonumber(MeteorEventConfig.ImpactVfxSeconds) or 0.35), function()
		for _, Descendant in ipairs(Burst:GetDescendants()) do
			if Descendant:IsA("ParticleEmitter") then
				Descendant.Enabled = false
			end
		end
		Debris:AddItem(Burst, Longest + 0.3)
	end)
end

-- The confirmation for picking one up.
--
-- FIRED FROM THE SERVER-CONFIRMED COUNT rather than from the prompt, in the State handler below: a
-- prompt-side sound would play on a press the server then refused - someone else's meteor, or one
-- pressed as the window shut - and this cannot.
local function PlayCollectSound()
	local Name = MeteorEventConfig.CollectSoundName
	if not Name or Name == "" then
		return
	end
	-- Through UiSfx like every other non-positional cue, so it sits under the player's own SFX volume
	-- rather than ignoring the settings menu.
	pcall(UiSfx.Play, Name)
end

-- THE MUSIC SWAP.
--
-- PlaylistController.SetForced(Name) overrides whichever playlist the region would pick, and
-- SetForced(nil) hands it back. FADED either side, because the swap itself is a hard cut:
-- SyncCurrentPlaylist calls StopAllTracks() and then Play().
--
-- Resolved lazily - PlaylistController is a RIVET module started by GameplayBootstrap, and requiring
-- it from the top of a GAME file risks ordering trouble for no benefit.
local CachedPlaylistController = nil
local MusicToken = 0

local function GetPlaylistController()
	if CachedPlaylistController == nil then
		local Rivet = ClientRoot:FindFirstChild("RIVET")
		local Audio = Rivet and Rivet:FindFirstChild("Audio")
		local Module = Audio and Audio:FindFirstChild("PlaylistController")
		CachedPlaylistController = Module and require(Module) or false
	end
	return CachedPlaylistController or nil
end

local function SetEventMusic(On)
	local Playlist = GetPlaylistController()
	if not Playlist or not Playlist.SetForced then
		return
	end

	local Name = On and (MeteorEventConfig.MusicPlaylistName or "MeteorEvent") or nil
	local Group = SoundService:FindFirstChild("MusicSoundGroup")

	if not Group then
		Playlist.SetForced(Name)
		return
	end

	-- Cancels an overlapping transition. Without this, an event ending while its own opening fade was
	-- still running would restore the half-faded volume it happened to catch, and the music would stay
	-- quiet for the rest of the session.
	MusicToken += 1
	local Token = MusicToken

	-- Captured BEFORE the fade, so whatever the player's own music setting is, is what comes back.
	local Restore = Group.Volume
	local Half = math.max(0.05, (tonumber(MeteorEventConfig.MusicFadeSeconds) or 1.6) / 2)

	task.spawn(function()
		local Down = TweenService:Create(Group, TweenInfo.new(Half), { Volume = 0 })
		Down:Play()
		Down.Completed:Wait()

		if MusicToken ~= Token then
			return
		end

		Playlist.SetForced(Name)

		-- A beat for the swap to land before the volume comes back, or it rises over the old track.
		task.wait(0.35)

		if MusicToken ~= Token then
			return
		end

		TweenService:Create(Group, TweenInfo.new(Half), { Volume = Restore }):Play()
	end)
end

local function EnsureUi()
	if Bar and Bar.Parent then
		return true
	end

	local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local GameUi = PlayerGui and PlayerGui:FindFirstChild("GameUI")
	if not GameUi then
		return false
	end

	-- ONE WIDGET, not a bar plus a banner.
	--
	-- The Magic event splits them because there they are alternatives - health when you are at the
	-- tree, a countdown when you are not. This event has no proximity at all: the meteors land on your
	-- own island and the bar is always relevant, so the timer lives ON it rather than on a second
	-- thing competing for the same strip of screen.
	Bar = GameUi:FindFirstChild(MeteorEventConfig.BarName or "MeteorEventBar")
	if not Bar then
		return false
	end

	BarFill = Bar:FindFirstChild("Fill", true)
	BarLabel = Bar:FindFirstChild("Label")
	BarTimer = Bar:FindFirstChild("Timer")
	BarSubtext = Bar:FindFirstChild("Subtext")

	-- HOME IS CAPTURED ONCE, EVER.
	--
	-- It used to be recaptured every time this ran, and this runs again whenever Bar.Parent goes nil -
	-- which happens on respawn, since GameUI is rebuilt. If that landed while the bar was slid away,
	-- "home" became the OFF-SCREEN position and the bar slid back to nowhere for the rest of the
	-- session. That is a bar that works and then vanishes a few seconds in and never returns.
	if not BarHome then
		BarHome = Bar.Position
		BarAway = UDim2.new(
			BarHome.X.Scale, BarHome.X.Offset,
			tonumber(MeteorEventConfig.BannerHiddenY) or -0.28, 0
		)
	end

	-- Re-found after a respawn, so the slide state is not carried over from a frame that no longer
	-- exists.
	BarShown = nil
	Bar.Position = BarHome
	Bar.Visible = false

	return BarFill ~= nil and BarLabel ~= nil
end

-- Shows or hides the bar, AND CORRECTS IT IF IT HAS DRIFTED (v3.9.35).
--
-- This used to be a pure transition: it returned immediately when the requested state matched the
-- last one, and trusted that the bar was therefore where it belonged. It was not.
--
-- MEASURED: mid-event, with the server still sending active=true and three minutes left, the bar
-- jumped to the hidden position in a single frame - no tween, no state packet - and stayed there for
-- the rest of the window while the label and timer behind it kept updating. Nudging it back home by
-- hand proved nothing was writing it: it sat where it was put. So the bar was off-screen while this
-- function believed it was shown, and every later call returned at the first line without looking.
-- That is Marc's "banner disappears after a while", and it is a bar that is still running - which is
-- why the count kept being right underneath it.
--
-- The transition below is unchanged. What is new is that a call which agrees with the current state
-- now ASSERTS that state instead of assuming it. This runs every Heartbeat from UpdateVisibility, so
-- however the bar comes adrift - this way or any other - it is back within a frame. Two comparisons
-- and no writes in the normal case.
--
-- A TWEEN IN FLIGHT OWNS THE POSITION and is left alone, or the assert would fight the slide it is
-- meant to protect.
local function SetBarShown(Shown)
	if not Bar then
		return
	end

	if BarShown == Shown then
		if BarTween and BarTween.PlaybackState == Enum.PlaybackState.Playing then
			return
		end

		local Want = Shown and BarHome or BarAway
		if Want and Bar.Position ~= Want then
			Bar.Position = Want
		end
		if Bar.Visible ~= Shown then
			Bar.Visible = Shown
		end
		return
	end

	local First = BarShown == nil
	BarShown = Shown

	if BarTween then
		BarTween:Cancel()
		BarTween = nil
	end

	if First then
		Bar.Position = Shown and BarHome or BarAway
		Bar.Visible = Shown
		return
	end

	Bar.Visible = true

	local Seconds = math.max(0.05, tonumber(MeteorEventConfig.BannerSlideSeconds) or 0.35)
	BarTween = TweenService:Create(
		Bar,
		TweenInfo.new(Seconds, Enum.EasingStyle.Quad,
			Shown and Enum.EasingDirection.Out or Enum.EasingDirection.In),
		{ Position = Shown and BarHome or BarAway }
	)

	local Tween = BarTween
	BarTween:Play()

	if not Shown then
		Tween.Completed:Connect(function()
			if BarTween == Tween and BarShown == false then
				Bar.Visible = false
			end
		end)
	end
end

local function UpdateBar()
	if not EnsureUi() or not Collected or not Target then
		return
	end

	local Fraction = math.clamp(Collected / math.max(1, Target), 0, 1)
	TweenService:Create(BarFill, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = UDim2.fromScale(Fraction, 1) }):Play()
	BarLabel.Text = string.format("%d / %d", Collected, Target)
end

local function UpdateTimer()
	if not EnsureUi() or not EndsAt then
		return
	end

	local Left = math.max(0, math.floor(EndsAt - ServerClock.Now()))
	if BarTimer then
		BarTimer.Text = string.format("%d:%02d", math.floor(Left / 60), Left % 60)
	end

	-- Measured from the START of the window, so someone joining at minute eight is not told meteors
	-- have just started falling.
	if BarSubtext and WindowStartedAt then
		local Elapsed = ServerClock.Now() - WindowStartedAt
		BarSubtext.Visible = Elapsed >= 0
			and Elapsed <= (tonumber(MeteorEventConfig.SubtextSeconds) or 15)
	end
end

-- IT NEVER STEPS ASIDE ANY MORE.
--
-- This used to hide the bar whenever BannerQueue had something showing, so an unlock or shop banner
-- would take the slot. In practice the bar vanished mid-event and did not reliably come back - and a
-- progress bar you cannot see is worse than two things overlapping for a few seconds.
--
-- While the event is running, the bar is up. Full stop.
-- THE FRIENDSHIP BAR HAS THE TOP STRIP WHILE IT IS UP (Marc, v3.9.194): "if ur on their island only the
-- friends ui should show up". Both bars are authored in the same slot, so this one slides away while
-- FriendshipController is showing its bar and comes back on its own the frame it goes - this runs
-- every Heartbeat, so nothing has to remember to restore it.
local function FriendshipBarUp()
	local GameUi = Bar and Bar.Parent
	local Friendship = GameUi and GameUi:FindFirstChild("FriendshipBar")
	return Friendship ~= nil and Friendship.Visible
end

local function UpdateVisibility()
	if not EnsureUi() then
		return
	end

	SetBarShown(IsActive == true and not FriendshipBarUp())
end

function MeteorEventController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if MeteorEventConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Folder = Communication:WaitForChild("GAME"):WaitForChild("MeteorEvent")

		Folder:WaitForChild("State").OnClientEvent:Connect(function(NewCollected, NewTarget, Active, NewEndsAt)
			local WasActive = IsActive
			-- Kept before the overwrite: the pickup sound is the DIFFERENCE between two counts, and
			-- the server only ever sends a total.
			local WasCollected = Collected
			Collected, Target = NewCollected, NewTarget
			IsActive = Active == true
			EndsAt = NewEndsAt

			-- ONLY ON A REAL RISE, and only from a number. The first packet of a session arrives with
			-- WasCollected nil, and a player joining mid-event with progress already banked should not
			-- be greeted by a collect sound they did not just earn.
			if IsActive and type(WasCollected) == "number" and type(NewCollected) == "number"
				and NewCollected > WasCollected then
				PlayCollectSound()
			end

			if IsActive ~= WasActive then
				SetEventSky(IsActive)
				SetEventMusic(IsActive)
				if IsActive then
					WindowStartedAt = ServerClock.Now()
				end
			end

			UpdateBar()
			UpdateTimer()
			UpdateVisibility()
		end)

		-- FireAllClients, so you hear your neighbour's island getting hit too. The sound is positional,
		-- so a meteor on someone else's island is only audible if you are standing near it.
		Folder:WaitForChild("Impact").OnClientEvent:Connect(function(Position)
			if typeof(Position) == "Vector3" then
				PlayImpact(Position)
				PlayImpactVfx(Position)
			end
		end)

		Folder:WaitForChild("Finished").OnClientEvent:Connect(function(Count, Goal, Paid, Complete)
			-- Paid is the LIST the server actually granted, already filtered to what landed - so the
			-- banner cannot claim something a stack cap refused. Nil for anyone below the minimum.
			local Rewards = (type(Paid) == "table") and Paid or nil

			if Rewards and #Rewards > 0 then
				pcall(function()
					RewardsController.ShowLoot(
						Rewards,
						Complete and (MeteorEventConfig.LootTitle or "Meteor Shower Complete!")
							or (MeteorEventConfig.ConsolationTitle or "Meteor Shower Ended"),
						tonumber(MeteorEventConfig.LootHoldSeconds) or 5
					)
				end)

				-- Fireworks for a finish, not for the consolation: one is a win and the other is a
				-- thank-you for trying.
				if Complete then
					pcall(RewardsController.PlayFireworks)
				end
			end
		end)

		RunService.Heartbeat:Connect(UpdateVisibility)

		task.spawn(function()
			while true do
				task.wait(1)
				UpdateTimer()
			end
		end)
	end)
end

return MeteorEventController
