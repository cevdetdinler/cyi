-- MagicEventController.luau
-- Swinging at the centre-island event tree, and the two widgets that report it.
--
-- THE SERVER OWNS THE COUNT. This draws what it is told and predicts nothing. That matters more here
-- than on a Mega Tree: the bar moves because of OTHER PEOPLE as much as because of you, so a client
-- that guessed its own damage would show a number nobody else agrees with.
--
-- THE SWING IS NOT PLAYED HERE. ResourceNodeController already swings the held tool on input, so a
-- swing at the event tree animates for free. This only sends the hit.
--
-- ONE WIDGET. GameUI.MagicEventBar carries the health, the countdown and the spawn line together, and
-- is up for the whole event. It used to be a bar plus a banner swapping on proximity, which meant
-- losing the clock exactly when you were fighting and gave the banner a hiding path it could get
-- stuck in.
-- top of the screen and are never both up: near the tree you want the health, from your own island you
-- want to know the event is running and how long is left. Both are AUTHORED in StarterGui, so they can
-- be restyled without touching this file.
--
-- API:
--   MagicEventController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MagicEventConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MagicEventConfig"))
-- EndsAt is a SERVER stamp, so the countdown is measured against the server's clock rather than the
-- player's own - a client with a skewed system clock would otherwise show a window minutes out from
-- everyone else's. Same reason the Mega Tree's respawn countdown uses it.
local ServerClock = require(Shared:WaitForChild("GAME"):WaitForChild("Time"):WaitForChild("ServerClock"))
local ClientRoot = script.Parent.Parent.Parent
local FireworkEffect = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Effects"):WaitForChild("FireworkEffect"))
local RewardsController = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Progression"):WaitForChild("RewardsController"))
-- The event banner shares the top-centre slot with every unlock, achievement and shop banner, so it
-- has to know when one of those is up.
local BannerQueue = require(ClientRoot:WaitForChild("GAME"):WaitForChild("UI"):WaitForChild("BannerQueue"))

local MagicEventController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local RequestHitRemote = nil

local Health, Total = nil, nil
local IsActive = false
local EndsAt = nil

local IsHolding = false
local LastRequestClock = 0

-- LighthouseController owns Lighting. Resolved lazily rather than at the top of the file: the client
-- GameBootstrap starts the lighthouse first, but a load-time require would make that ordering load
-- bearing instead of incidental.
local CachedLighthouse = nil

local function GetLighthouse()
	if CachedLighthouse == nil then
		local Module = script.Parent:FindFirstChild("LighthouseController")
		CachedLighthouse = Module and require(Module) or false
	end

	return CachedLighthouse or nil
end

-- Whether the event currently has the sky. Tracked so it is only ever handed back once, and only by
-- whoever took it.
local HasSky = false

-- BORROWS THE SKY, and hands it back through GetMode.
--
-- Never snapshots Lighting and restores it. The Mega Tree cutscene documents why: a snapshot returns
-- whatever happened to be applied when the event started, so a player who had chosen Night and then
-- rejoined mid-event would be handed back Day. Apply(GetMode()) returns them to WHAT THEY CHOSE.
local function SetEventSky(On)
	if HasSky == On then
		return
	end

	local Lighthouse = GetLighthouse()
	if not Lighthouse then
		return
	end

	HasSky = On

	local Ok, Err = pcall(function()
		if On then
			Lighthouse.Apply(MagicEventConfig.SkyPresetName or "Magic")
		else
			Lighthouse.Apply(Lighthouse.GetMode())
		end
	end)

	if not Ok then
		warn("[MagicEventController] sky swap failed: " .. tostring(Err))
	end
end

-- THE RUMBLE. SFX.Rumble is 117 seconds long against a six second move, so it is faded out rather
-- than left to run - unfaded it would still be grinding away several minutes into the fight.
--
-- Used for BOTH directions: the island coming up and going back down are the same mechanism, and the
-- sink sounded oddly silent without it. Seconds is passed in so the fade starts as the island settles
-- either way, rather than being hardcoded to the rise.
local function PlayRumble(Seconds)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(MagicEventConfig.RumbleSoundName or "Rumble", true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	local Sound = Template:Clone()
	-- NOT parented to a part. The island is 786 studs away when this plays and the whole point is that
	-- everyone hears it wherever they are; falloff would silence it for exactly the people it is
	-- meant to summon.
	Sound.Parent = SoundService
	Sound.Volume = tonumber(MagicEventConfig.RumbleVolume) or 0.6
	Sound:Play()

	local Move = math.max(0.1, tonumber(Seconds) or tonumber(MagicEventConfig.RiseSeconds) or 6)
	local Fade = math.max(0.1, tonumber(MagicEventConfig.RumbleFadeSeconds) or 3)

	-- Fade STARTS as the island settles, so the rumble covers the movement and then lets go.
	task.delay(Move, function()
		if Sound.Parent then
			TweenService:Create(Sound, TweenInfo.new(Fade), { Volume = 0 }):Play()
		end
	end)

	Debris:AddItem(Sound, Move + Fade + 1)
end

local Bar, BarFill, BarLabel = nil, nil, nil
local BarTimer, BarSubtext = nil, nil

-- The banner's authored position, captured once, and where it goes to get out of the way.
local BarHome = nil
local BarAway = nil
-- Tri-state: nil until the first call, so the very first hide snaps rather than sliding a banner up
-- from home for an event that is not even running.
local BarShown = nil
local BarTween = nil

local function GetRoot()
	local Character = LocalPlayer.Character
	return Character and Character:FindFirstChild("HumanoidRootPart")
end

local function GetTree()
	local Model = workspace:FindFirstChild(MagicEventConfig.ModelName or "MagicEvent")
	return Model and Model:FindFirstChild(MagicEventConfig.TreeName or "Magic_Tree") or nil
end

-- FLAT, on XZ. Must be the SAME measurement the server re-checks with, or the client aims at a range
-- the server refuses and swings silently do nothing.
local function GetFlatDistance(Tree)
	local Root = GetRoot()
	if not Root then
		return nil
	end

	local Ok, Frame = pcall(function()
		return Tree:GetBoundingBox()
	end)
	if not Ok or not Frame then
		return nil
	end

	return (Vector3.new(Frame.Position.X, 0, Frame.Position.Z)
		- Vector3.new(Root.Position.X, 0, Root.Position.Z)).Magnitude
end

local function PlaySound(Name, Parent, PitchVariance, BasePitch)
	if not Name or not Parent then
		return
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(Name, true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	local Sound = Template:Clone()
	-- Parented to a PART so it has falloff. A Sound on a Model plays globally at full volume, which is
	-- the trap the minecart and the lucky block both hit.
	Sound.Parent = Parent
	Sound.RollOffMinDistance = tonumber(MagicEventConfig.SoundMinDistance) or 40
	Sound.RollOffMaxDistance = tonumber(MagicEventConfig.SoundMaxDistance) or 400

	local Pitch = tonumber(BasePitch) or 1
	if PitchVariance and PitchVariance > 0 then
		Pitch += (math.random() * 2 - 1) * PitchVariance
	end
	Sound.PlaybackSpeed = math.max(0.1, Pitch)

	Sound:Play()
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 4))
end

-- Finds the authored widgets. Retried rather than resolved once, because GameUI may not have been
-- copied into PlayerGui yet when Start runs.
local function EnsureUi()
	if Bar and Bar.Parent then
		return true
	end

	local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local GameUi = PlayerGui and PlayerGui:FindFirstChild("GameUI")
	if not GameUi then
		return false
	end

	-- ONE WIDGET, matching the Meteor Shower.
	--
	-- This used to be a bar plus a banner that swapped on proximity - health at the tree, a countdown
	-- away from it. That meant losing the clock exactly when you were fighting and most needed to know
	-- how long was left, and it gave the banner a hiding path that stranded it off screen. The timer
	-- now lives on the bar and the bar is simply up for the whole event.
	Bar = GameUi:FindFirstChild(MagicEventConfig.BarName or "MagicEventBar")
	if not Bar then
		return false
	end

	BarFill = Bar:FindFirstChild("Fill", true)
	BarLabel = Bar:FindFirstChild("Label")
	BarTimer = Bar:FindFirstChild("Timer")
	BarSubtext = Bar:FindFirstChild("Subtext")

	-- Captured ONCE. Re-reading it on a later pass, while the bar happened to be slid away, made
	-- "home" the off-screen position and the bar never came back.
	if not BarHome then
		BarHome = Bar.Position
		BarAway = UDim2.new(
			BarHome.X.Scale, BarHome.X.Offset,
			tonumber(MagicEventConfig.BannerHiddenY) or -0.28, 0
		)
	end

	BarShown = nil
	Bar.Position = BarHome
	Bar.Visible = false

	return BarFill ~= nil and BarLabel ~= nil
end

-- SLIDES the banner in or out of the top of the screen.
--
-- Guarded on its own state, because UpdateVisibility runs every frame - without this it would start a
-- fresh tween sixty times a second and the banner would never actually travel anywhere.
local function SetBarShown(Shown)
	if not Bar then
		return
	end

	if BarShown == Shown then
		-- ALREADY IN THE WANTED STATE ACCORDING TO US - but something else may have moved it since.
		--
		-- This guard used to return unconditionally, and because UpdateVisibility runs every frame off a
		-- CACHED flag rather than off the widget, anything that set Bar.Visible = false left the bar
		-- stuck hidden for the rest of the event: the controller believed it was already showing and
		-- never looked. Reproduced by hiding it externally mid-event - three seconds later it was still
		-- hidden with the fight still running.
		--
		-- Only ever corrects the SHOWN case. Hiding is left alone, because during the outbound slide the
		-- bar is deliberately Visible for the length of the tween.
		if Shown and not Bar.Visible then
			Bar.Visible = true
			-- Position too, unless a slide is actually in flight - that tween owns it.
			if not (BarTween and BarTween.PlaybackState == Enum.PlaybackState.Playing) then
				Bar.Position = BarHome
			end
		end

		-- AND THE HIDDEN CASE, once no slide is in flight (v3.9.422) [Marc: a YouTuber's video - after the
		-- tutorial the bar was stuck on screen at "2000 / 2000" and "0:00"]. The tutorial hides this bar
		-- and RESTORES what it was when the tutorial began (TutorialController.RestoreChrome). Join during
		-- an event, the event ends mid-tutorial, and the restore switches the bar back ON with nothing
		-- running - and this guard only ever corrected the shown case, so it stayed. The outbound slide is
		-- still safe: it is a playing tween, which this waits for. Same rule MeteorEventController uses.
		if not Shown and Bar.Visible
			and not (BarTween and BarTween.PlaybackState == Enum.PlaybackState.Playing) then
			Bar.Visible = false
			if BarAway then
				Bar.Position = BarAway
			end
		end

		return
	end

	local First = BarShown == nil
	BarShown = Shown

	if BarTween then
		BarTween:Cancel()
		BarTween = nil
	end

	-- The first call snaps. Sliding at startup would either announce an event that is not running or
	-- show the banner at home for a frame before it left.
	if First then
		Bar.Position = Shown and BarHome or BarAway
		Bar.Visible = Shown
		return
	end

	-- Visible for the whole journey either way, or the outbound slide would be invisible.
	Bar.Visible = true

	local Seconds = math.max(0.05, tonumber(MagicEventConfig.BannerSlideSeconds) or 0.35)
	local Direction = Shown and Enum.EasingDirection.Out or Enum.EasingDirection.In

	BarTween = TweenService:Create(
		Bar,
		TweenInfo.new(Seconds, Enum.EasingStyle.Quad, Direction),
		{ Position = Shown and BarHome or BarAway }
	)

	local Tween = BarTween
	BarTween:Play()

	if not Shown then
		-- Switched off only once it has actually left, and only if this is still the tween that started
		-- it - a banner told to come back mid-slide must not be hidden underneath itself.
		Tween.Completed:Connect(function()
			if BarTween == Tween and BarShown == false then
				Bar.Visible = false
			end
		end)
	end
end

local function FormatClock(Seconds)
	Seconds = math.max(0, math.floor(Seconds))
	return string.format("%d:%02d", math.floor(Seconds / 60), Seconds % 60)
end

-- WHICH WIDGET IS UP. Cheap enough to run every frame; sets nothing but Visible.
--
-- IT NEVER STEPS ASIDE ANY MORE. This used to hide the bar and banner whenever BannerQueue had
-- something showing, so an unlock or shop banner would take the slot. In practice that meant the event
-- UI vanished mid-event and, whenever anything went wrong with the slide, did not come back - and a
-- boss health bar that disappears while you are fighting is far worse than two banners overlapping
-- for three seconds.
--
-- While the event is running the widgets are up. Full stop.
-- THE FRIENDSHIP BAR HAS THE TOP STRIP WHILE IT IS UP (Marc, v3.9.194): "if ur on their island only the
-- friends ui should show up". Same slot as this bar. Folded into Want below, so the authoritative
-- re-assert (which only runs while Want is true) cannot fight it, and the bar slides back the frame
-- the friendship bar goes.
local function FriendshipBarUp()
	local GameUi = Bar and Bar.Parent
	local Friendship = GameUi and GameUi:FindFirstChild("FriendshipBar")
	return Friendship ~= nil and Friendship.Visible
end

local function UpdateVisibility()
	if not EnsureUi() then
		return
	end

	-- UP FOR THE WHOLE EVENT. No proximity swap and no stepping aside for other banners: a boss health
	-- bar that vanishes while you are fighting is worse than two things sharing the top of the screen.
	local Want = IsActive == true and Health ~= nil and Total ~= nil and Health > 0 and not FriendshipBarUp()
	SetBarShown(Want)

	-- AUTHORITATIVE WHILE THE FIGHT IS ON [v3.9.102].
	--
	-- FIVE ATTEMPTS AT THIS BAR HAVE FAILED, and every one of them tried to identify what was hiding
	-- it: a dropped join sync (v3.9.65), the tutorial replaying (v3.9.98), the server twin of that
	-- (v3.9.99), a HudPush omission (v3.9.101). Each was a real bug. None of them closed the report.
	--
	-- So this stops asking. While the event is running, this frame re-asserts the bar every Heartbeat -
	-- whatever hid it, known or unknown, it comes back within about a sixtieth of a second. The cause no
	-- longer has to be understood for the symptom to be gone.
	--
	-- POSITION AS WELL AS Visible, because they are two different ways to lose a widget: Visible false
	-- hides it, and a Position of BannerHiddenY (-0.28) parks it off the top of the screen while it is
	-- still perfectly "visible". Both have been seen on this bar.
	--
	-- THE ONE THING ALLOWED TO OVERRIDE IT IS THE TUTORIAL, which hides the event HUD ON PURPOSE
	-- (v3.9.80) and which we can see directly. Without that exception this would fight HideChrome's
	-- property guard at 60Hz and the bar would strobe through onboarding.
	--
	-- NOT A LICENCE TO STOP LOOKING. The watchdog above still reports every hide, so the underlying
	-- cause is still named in the console even though the player no longer suffers it.
	if Want and not (BarTween and BarTween.PlaybackState == Enum.PlaybackState.Playing) then
		local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		local Overlay = PlayerGui and PlayerGui:FindFirstChild("TutorialOverlay")
		if not (Overlay and Overlay.Enabled) then
			if not Bar.Visible then
				Bar.Visible = true
			end
			if BarHome and Bar.Position ~= BarHome then
				Bar.Position = BarHome
			end
		end
	end
end

-- THE HEALTH. Driven by State only, never polled - the fill is tweened, and starting a fresh tween
-- every frame would fight the last one and the bar would never arrive.
local function UpdateHealth()
	if not EnsureUi() or not Health or not Total then
		return
	end

	local Fraction = math.clamp(Health / math.max(1, Total), 0, 1)

	-- TWEENED, not snapped. Other people's hits arrive in batches on the broadcast tick, so a snapped
	-- bar would visibly step rather than drain.
	TweenService:Create(
		BarFill,
		TweenInfo.new(tonumber(MagicEventConfig.BarFadeSeconds) or 0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = UDim2.fromScale(Fraction, 1) }
	):Play()

	BarLabel.Text = string.format("%d / %d", Health, Total)
end

-- THE COUNTDOWN AND THE SPAWN LINE. Ticks on its own: the server only speaks when the health changes,
-- and a timer that froze whenever nobody was swinging would be worse than no timer at all.
local function UpdateTimer()
	if not EnsureUi() or not EndsAt then
		return
	end

	local Left = EndsAt - ServerClock.Now()

	if BarTimer then
		BarTimer.Text = FormatClock(Left)
	end

	-- The spawn line is measured from the START OF THE WINDOW, not from when this player first saw the
	-- bar. Someone who joins at minute eight should not be told the tree has just spawned.
	--
	-- SubtextSeconds = 0 MEANS FOR THE WHOLE WINDOW (v3.9.65). At 15 seconds the line explaining what
	-- the event is disappeared while the health and the clock beside it stayed for fifteen minutes,
	-- which is what Marc reported. See the note on the setting in MagicEventConfig.
	if BarSubtext then
		local Hold = tonumber(MagicEventConfig.SubtextSeconds) or 15
		if Hold <= 0 then
			-- Still gated on the window itself, so it goes with the bar rather than outliving it.
			BarSubtext.Visible = Left > 0
		else
			local Window = tonumber(MagicEventConfig.OpenSeconds) or 600
			local Elapsed = Window - Left
			BarSubtext.Visible = Elapsed >= 0 and Elapsed <= Hold
		end
	end
end

-- SHOWS OR HIDES THE TREE. Client-side, because it has to happen on the beat of the explosion and
-- only the client knows when that is.
--
-- Transparency and CanCollide rather than destroying the model: the island sinks twenty seconds later
-- with the tree still parented to it, and the next window needs the same tree back.
--
-- THE AUTHORED TRANSPARENCY IS REMEMBERED, so parts authored partly transparent are not restored as
-- fully opaque. Emitters are switched separately - transparency does nothing to a ParticleEmitter, so
-- without this the leaves keep raining out of thin air above a tree that is not there.
local function SetTreeShown(Shown)
	local Tree = GetTree()
	if not Tree then
		return
	end

	for _, Descendant in ipairs(Tree:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			if Descendant:GetAttribute("AuthoredTransparency") == nil then
				Descendant:SetAttribute("AuthoredTransparency", Descendant.Transparency)
			end

			Descendant.Transparency = Shown and Descendant:GetAttribute("AuthoredTransparency") or 1
			Descendant.CanCollide = Shown and Descendant:GetAttribute("AuthoredTransparency") == 0

		elseif Descendant:IsA("ParticleEmitter") or Descendant:IsA("Beam") or Descendant:IsA("Trail")
			or Descendant:IsA("Smoke") or Descendant:IsA("Fire") or Descendant:IsA("Sparkles")
		then
			if Descendant:GetAttribute("AuthoredEnabled") == nil then
				Descendant:SetAttribute("AuthoredEnabled", Descendant.Enabled)
			end

			-- The server owns whether the island's effects run at all, so this only ever turns them
			-- OFF with the tree. Turning them back on is the server's job on the next rise.
			if not Shown then
				Descendant.Enabled = false
				if Descendant:IsA("ParticleEmitter") then
					-- Clears particles already in flight, or the last handful drift down over empty
					-- air for a few seconds after the tree has gone.
					Descendant:Clear()
				end
			end
		end
	end
end

-- Feedback scales with damage, so the last hits land far harder than the first.
local function Escalation(Health, Total)
	local Done = 1 - math.clamp(Health / math.max(1, Total), 0, 1)
	local From = tonumber(MagicEventConfig.EscalationStart) or 1
	local To = tonumber(MagicEventConfig.EscalationEnd) or 2.6
	local Exponent = tonumber(MagicEventConfig.EscalationExponent) or 1.7
	return From + (To - From) * (Done ^ Exponent)
end

local function ShakeCamera(Studs, Seconds)
	Studs = tonumber(Studs) or 0
	Seconds = tonumber(Seconds) or 0
	if Studs <= 0 or Seconds <= 0 then
		return
	end

	-- Honours the player's own RIVET setting, the same as every other shake in the game.
	if LocalPlayer:GetAttribute("CameraShake") == false then
		return
	end

	task.spawn(function()
		local Camera = workspace.CurrentCamera
		if not Camera then
			return
		end

		local Elapsed = 0
		while Elapsed < Seconds do
			local Delta = RunService.RenderStepped:Wait()
			Elapsed += Delta
			local Falloff = 1 - (Elapsed / Seconds)
			Camera.CFrame = Camera.CFrame * CFrame.new(
				(math.random() * 2 - 1) * Studs * Falloff,
				(math.random() * 2 - 1) * Studs * Falloff,
				0
			)
		end
	end)
end

-- THE DEATH SEQUENCE, lifted from MegaTreeController.PlayDestroyVfx with this tree's proportions.
--
-- Parented to a throwaway anchored holder rather than to the tree: the island starts sinking twenty
-- seconds later, and emitters left inside it would ride down into the seabed mid-burst.
local function PlayDestroyVfx()
	local Tree = GetTree()
	if not Tree then
		return
	end

	local Ok, Frame, Size = pcall(function()
		return Tree:GetBoundingBox()
	end)
	if not Ok or not Frame then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(MagicEventConfig.DestroyVfxFolder or "FX_Assets")
	if not Folder then
		warn("[MagicEvent] FX folder missing, no destruction burst")
		return
	end

	local Centre = Frame.Position
	local Seconds = tonumber(MagicEventConfig.DestroyVfxSeconds) or 0.9
	local Scale = math.max(1, tonumber(MagicEventConfig.DestroyVfxScale) or 12)
	local Points = math.max(1, math.floor(tonumber(MagicEventConfig.DestroyVfxBurstPoints) or 5))

	local Holder = Instance.new("Part")
	Holder.Name = "_MagicEventVfx"
	Holder.Anchored = true
	Holder.CanCollide = false
	Holder.CanQuery = false
	Holder.CanTouch = false
	Holder.Transparency = 1
	Holder.Size = Vector3.one
	Holder.CFrame = CFrame.new(Centre)
	Holder.Parent = workspace

	local Bottom = Centre.Y - (Size.Y / 2)

	for _, Name in ipairs(MagicEventConfig.DestroyVfxNames or {}) do
		local Template = Folder:FindFirstChild(Name)
		if not Template or not Template:IsA("BasePart") then
			warn(string.format("[MagicEvent] FX %q missing or not a BasePart, skipped", tostring(Name)))
			continue
		end

		for Index = 1, Points do
			local Clone = Template:Clone()

			-- Set on the CLONE ITSELF, not just its descendants: GetDescendants does not include the
			-- part it is called on, and the Mega Tree version was silently missing these once.
			Clone.Anchored = true
			Clone.CanCollide = false
			Clone.CanQuery = false
			Clone.CanTouch = false
			Clone.Transparency = 1
			Clone.Size = Template.Size * Scale

			-- Spread from the base upward, so the whole trunk bursts rather than one buried point.
			local Height = Bottom + (Size.Y * (Index - 0.5) / Points)
			Clone.CFrame = CFrame.new(Centre.X, Height, Centre.Z)
			Clone.Parent = Holder

			for _, Descendant in ipairs(Clone:GetDescendants()) do
				if Descendant:IsA("ParticleEmitter") then
					Descendant.Enabled = true
					task.delay(Seconds, function()
						if Descendant.Parent then
							Descendant.Enabled = false
						end
					end)
				end
			end
		end
	end

	-- Long enough for the last particle to finish rather than blinking them out mid-flight.
	Debris:AddItem(Holder, Seconds + 6)
end

-- FIREWORKS AROUND THE PLAYER, not the tree.
--
-- The Mega Tree learned this: by the time these fire the tree is gone, and a burst centred on empty
-- ground reads as unrelated to anything. Everyone standing there gets their own.
--
-- Delayed slightly so the explosion reads first rather than the two landing on the same frame.
local function PlayFireworks()
	local Root = GetRoot()
	if not Root then
		return
	end

	local Origin = Root.Position
	task.delay(tonumber(MagicEventConfig.FireworkDelay) or 0.35, function()
		FireworkEffect.Play(Origin, {
			Count = math.max(1, math.floor(tonumber(MagicEventConfig.FireworkCount) or 8)),
			SpreadStuds = tonumber(MagicEventConfig.FireworkSpreadStuds) or 16,
			StaggerSeconds = tonumber(MagicEventConfig.FireworkStaggerSeconds) or 0.14,
		})
	end)
end

-- THE MUSIC SWAP.
--
-- PlaylistController.SetForced(Name) overrides whichever playlist the player's region would otherwise
-- pick, and SetForced(nil) hands it straight back - so the player's own music resumes wherever their
-- region says it should, rather than this having to remember what was playing.
--
-- FADED, because the swap itself is a hard cut: SyncCurrentPlaylist calls StopAllTracks() and then
-- Play(). Dropping MusicSoundGroup to silence, swapping, and bringing it back turns that into a
-- transition without modifying RIVET.
--
-- Resolved lazily: PlaylistController is a RIVET module started by GameplayBootstrap, and requiring it
-- from the top of a GAME file risks ordering trouble for no benefit.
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
		warn("[MagicEvent/Music] PlaylistController not resolved - no swap")
		return
	end

	local Name = On and (MagicEventConfig.MusicPlaylistName or "MagicEvent") or nil
	local Group = SoundService:FindFirstChild("MusicSoundGroup")

	-- No group to fade: swap anyway rather than dropping the music change entirely.
	if not Group then
		Playlist.SetForced(Name)
		return
	end

	-- Cancels any transition already running. Without this, an event ending while its own opening fade
	-- was still in flight would restore the half-faded volume it happened to catch, and the music would
	-- stay quiet for the rest of the session.
	MusicToken += 1
	local Token = MusicToken

	-- Captured BEFORE the fade, so whatever the player's own music setting is, is what comes back.
	local Restore = Group.Volume
	local Half = math.max(0.05, (tonumber(MagicEventConfig.MusicFadeSeconds) or 1.6) / 2)

	task.spawn(function()
		local Down = TweenService:Create(Group, TweenInfo.new(Half), { Volume = 0 })
		Down:Play()
		Down.Completed:Wait()

		if MusicToken ~= Token then
			return
		end

		Playlist.SetForced(Name)

		-- PlaylistController re-resolves on its own 0.2s timer, so the swap needs a moment - otherwise
		-- the volume comes back up over the OLD track and the cut is audible after all.
		task.wait(0.35)

		if MusicToken ~= Token then
			return
		end

		TweenService:Create(Group, TweenInfo.new(Half), { Volume = Restore }):Play()
	end)
end

-- PER-HIT IMPACT PARTICLES, ported from MegaTreeController.PlayHitVfx.
--
-- Cloned into workspace rather than parented to the tree, so a burst still finishes if the tree is
-- hidden under it - which happens on the killing blow.
-- WHERE THE BURST GOES: on the trunk's surface, on the side the chopper is standing.
--
-- Anchored to the TRUNK PART, not to the tree's bounding box. The bounding box is dominated by the
-- 99-stud canopy and its centre sits 3.8 studs off the trunk's, so a fixed step back from it landed
-- the burst buried inside the wood on one side of the tree and out past the player on the other -
-- which is exactly the "behind my friend, invisible to me" behaviour.
--
-- Projected onto the trunk instead: take the direction from the trunk centre to whoever swung, and
-- step out by the trunk's own radius. That lands on the bark facing them wherever they stand.
local function GetTrunk(Tree)
	local Best, BestWidth = nil, 0
	for _, Descendant in ipairs(Tree:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			-- The widest LOW part is the trunk; the canopy is wider but sits far above it.
			local Width = math.min(Descendant.Size.X, Descendant.Size.Z)
			if Width > BestWidth and Descendant.Name:lower():find("leaves") == nil then
				Best, BestWidth = Descendant, Width
			end
		end
	end
	return Best
end

local function PlayHitVfx(FromPosition, Scale)
	local Name = MagicEventConfig.HitVfxName
	if not Name or Name == "" then
		return
	end

	local Tree = GetTree()
	if not Tree then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	if not GameAssets then
		return
	end

	-- Two folders, matching the node system: older effects live in Particles, newer ones in FX_Assets.
	local Folder = GameAssets:FindFirstChild(MagicEventConfig.HitVfxFolderName or "Particles")
	local Template = Folder and Folder:FindFirstChild(Name)
	if not Template and MagicEventConfig.HitVfxFallbackFolderName then
		local Fallback = GameAssets:FindFirstChild(MagicEventConfig.HitVfxFallbackFolderName)
		Template = Fallback and Fallback:FindFirstChild(Name)
	end
	if not Template or not Template:IsA("BasePart") then
		warn(string.format("[MagicEvent] hit VFX %q not found", tostring(Name)))
		return
	end

	local Ok, Frame = pcall(function()
		return Tree:GetBoundingBox()
	end)
	if not Ok or not Frame then
		return
	end

	-- The trunk where there is one, falling back to the bounding box if the model ever changes shape
	-- enough that no part reads as a trunk. Half the smaller horizontal dimension is the radius either
	-- way, so the fallback degrades sensibly instead of using a number tuned for a different tree.
	local Trunk = GetTrunk(Tree)
	local Anchor = Trunk and Trunk.Position or Frame.Position
	-- WHERE THE AXE MEETS THE WOOD, FOUND BY RAY [v3.9.96, Marc: "the VFX for the chop hit effect for
	-- the axe seems to be behind of the player"].
	--
	-- THE BOUNDING BOX LIED HERE TOO. This used to step out from the trunk's centre by
	-- (Size/2 - inset) = 37.4 - 3 = 34.4 studs, because Size is the only radius a part will tell you.
	-- But this mesh's box is mostly splayed roots: the REAL surface is about 7 studs from centre at
	-- swing height (measured in v3.9.95).
	--
	-- It was merely wrong before; v3.9.95's trunk check made it VISIBLY wrong. Players now stand
	-- 10-20 studs from the centre, so a burst pinned at 34.4 goes off 14 to 24 studs BEHIND them.
	--
	-- So stop computing the surface and ask for it: cast from the swinger at the trunk, include-
	-- filtered to the trunk alone, and use whatever the ray lands on. That is the bark wherever the
	-- artist actually put it, and it cannot drift if the model is re-authored.
	local Inset = tonumber(MagicEventConfig.HitVfxSurfaceInset) or 3

	local Toward = Vector3.new(Anchor.X - FromPosition.X, 0, Anchor.Z - FromPosition.Z)
	local Flat

	if Trunk and Toward.Magnitude > 0.001 then
		local TrunkParams = RaycastParams.new()
		TrunkParams.FilterType = Enum.RaycastFilterType.Include
		TrunkParams.FilterDescendantsInstances = { Trunk }

		-- A little beyond the swing reach, so the burst still resolves on the frame a player steps to
		-- the very edge of it.
		local Reach = (tonumber(MagicEventConfig.TrunkReachStuds) or 12) + 6
		local Cast = workspace:Raycast(FromPosition, Toward.Unit * Reach, TrunkParams)
		if Cast then
			-- Nudged INTO the wood so the particles emit from inside the bark rather than a hair off
			-- it. Clamped to 1 stud: the old inset of 3 was sized against a 37-stud radius and would
			-- push almost halfway through a trunk that is really only ~7.
			local Push = Toward.Unit * math.min(Inset, 1)
			Flat = Vector3.new(Cast.Position.X + Push.X, 0, Cast.Position.Z + Push.Z)
		end
	end

	-- FALLBACK for the frame where the ray finds nothing - a swing landing as the island sinks, say.
	-- The old arithmetic: wrong about the radius, but still on the tree's side of the world rather
	-- than nowhere at all.
	if not Flat then
		local Radius
		if Trunk then
			Radius = math.min(Trunk.Size.X, Trunk.Size.Z) / 2
		else
			local _, BoxSize = Tree:GetBoundingBox()
			Radius = math.min(BoxSize.X, BoxSize.Z) / 2
		end

		local Outward = Vector3.new(FromPosition.X - Anchor.X, 0, FromPosition.Z - Anchor.Z)
		if Outward.Magnitude < 0.001 then
			Outward = Vector3.xAxis
		end
		Outward = Outward.Unit
		Flat = Vector3.new(Anchor.X, 0, Anchor.Z) + Outward * math.max(1, Radius - Inset)
	end

	-- HEIGHT COMES FROM THE GROUND AT THE TRUNK, NOT FROM THE PLAYER [v3.9.92, Marc: "the hitting
	-- radius for the tree was so massive that it would show the vfx like in the air... it should work
	-- like how normal tree chopping work"].
	--
	-- This used to be `FromPosition.Y + HitVfxHeight`, where FromPosition is the chopper's ROOT - so
	-- the burst rode the player's height. MEASURED: the ground around this tree varies by EIGHT STUDS
	-- across three standing spots (root Y 53.13 / 56.05 / 47.88), so chopping from the high side put
	-- the burst well above where the trunk meets the island. That is the reported "in the air".
	--
	-- ResourceNodeController is the thing to copy: its origin is `BasePrimaryFrame.Position +
	-- HitVfxHeight` - measured from the NODE's own base - then stepped toward the chopper, so it sits
	-- at the foot of the thing being chopped whatever the chopper is standing on.
	--
	-- THE TRUNK'S BOUNDING BASE IS NOT THAT POINT, which is worth recording because it is the obvious
	-- thing to reach for and it is wrong: this trunk mesh runs 59 studs tall and is sunk deep into the
	-- island, so its base measures Y -13.41 against a player standing at ~50. A burst there is buried
	-- sixty studs underground.
	--
	-- So the ground is FOUND, by dropping a ray beside the trunk at the bark point. The tree itself is
	-- excluded or the ray would simply land on the trunk it started inside.
	local GroundParams = RaycastParams.new()
	GroundParams.FilterType = Enum.RaycastFilterType.Exclude
	GroundParams.FilterDescendantsInstances = { Tree, LocalPlayer.Character }

	local GroundHit = workspace:Raycast(
		Vector3.new(Flat.X, FromPosition.Y + 60, Flat.Z),
		Vector3.new(0, -240, 0),
		GroundParams)

	-- Falls back to the chopper's own feet, which is the best guess available if the probe finds
	-- nothing - and is still closer than the old root-relative height.
	local GroundY = GroundHit and GroundHit.Position.Y or (FromPosition.Y - 3)
	local Origin = Vector3.new(Flat.X, GroundY + (tonumber(MagicEventConfig.HitVfxHeight) or 3), Flat.Z)

	local Vfx = Template:Clone()
	Vfx.Anchored = true
	Vfx.CanCollide = false
	Vfx.CanQuery = false
	Vfx.CanTouch = false
	Vfx.CastShadow = false
	Vfx.Transparency = 1
	Vfx.CFrame = CFrame.new(Origin)

	local SizeScale = (tonumber(MagicEventConfig.HitVfxSizeScale) or 3.2) * (Scale or 1)
	local Emitters = {}
	local Longest = 0

	for _, Descendant in ipairs(Vfx:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Descendant.Anchored = true
			Descendant.CanCollide = false
			Descendant.CanQuery = false
			Descendant.CanTouch = false
		elseif Descendant:IsA("ParticleEmitter") then
			table.insert(Emitters, Descendant)
			Descendant.Enabled = true
			Longest = math.max(Longest, Descendant.Lifetime.Max)

			-- Scaled by the escalation too, so late hits throw noticeably more debris.
			if SizeScale ~= 1 then
				local Keypoints = {}
				for _, Key in ipairs(Descendant.Size.Keypoints) do
					table.insert(Keypoints, NumberSequenceKeypoint.new(Key.Time, Key.Value * SizeScale, Key.Envelope * SizeScale))
				end
				Descendant.Size = NumberSequence.new(Keypoints)
			end
		end
	end

	if #Emitters == 0 then
		Vfx:Destroy()
		return
	end

	Vfx.Parent = workspace

	local Active = tonumber(MagicEventConfig.HitVfxSeconds) or 0.12
	task.delay(Active, function()
		for _, Emitter in ipairs(Emitters) do
			if Emitter.Parent then
				Emitter.Enabled = false
			end
		end
	end)

	Debris:AddItem(Vfx, Active + Longest + 0.5)
end

-- STANDING ON THE EVENT ISLAND, rather than merely within range of the tree.
--
-- See MagicEventConfig.GroundCheckStuds for why this is not a radius: the island is not round, so no
-- single ChopRange both excludes the water and keeps all the land usable. Without this you could sit
-- in a boat off the shore and chop the boss.
--
-- Asked IDENTICALLY on the server, or the client would aim at a swing the server refuses and hits
-- would silently do nothing - the trap the two GetFlatDistance copies already document.
local function IsOnEventIsland(Root)
	local Island = workspace:FindFirstChild(MagicEventConfig.ModelName or "MagicEvent")
	if not Island or not Root then
		return false
	end

	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Exclude
	Params.FilterDescendantsInstances = { Root.Parent }

	local Depth = math.max(1, tonumber(MagicEventConfig.GroundCheckStuds) or 12)
	local Hit = workspace:Raycast(Root.Position, Vector3.new(0, -Depth, 0), Params)
	return Hit ~= nil and Hit.Instance:IsDescendantOf(Island)
end

-- DOES A SWING FROM HERE LAND ON THE TRUNK? [v3.9.95]
--
-- KEEP IN STEP WITH THE COPY IN MagicEventService.OnRequestHit. The two halves must agree or the
-- client aims at a swing the server refuses and hits silently do nothing - the same warning the two
-- GetFlatDistance copies already carry. (A shared module would be better; the Studio sandbox refused
-- to create one under Shared.GAME.World.)
--
-- INCLUDE-FILTERED TO THE TRUNK ALONE. The canopy and the VFX part are both CanQuery and both LARGER
-- than the trunk, so an ordinary ray is stopped by leaves before it reaches the bark. Filtering to one
-- part means nothing else can block the test or satisfy it.
local function CanHitTrunk(Tree, Root)
	local Trunk = GetTrunk(Tree)
	if not Trunk or not Root then
		return false
	end

	-- Flattened onto XZ, so looking at the sky or at your own feet does not matter.
	local Facing = Root.CFrame.LookVector
	local Flat = Vector3.new(Facing.X, 0, Facing.Z)
	if Flat.Magnitude < 0.001 then
		return false
	end

	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = { Trunk }

	local Reach = math.max(1, tonumber(MagicEventConfig.TrunkReachStuds) or 12)
	return workspace:Raycast(Root.Position, Flat.Unit * Reach, Params) ~= nil
end

local function TryHit()
	local Tree = GetTree()
	if not Tree or not RequestHitRemote then
		return
	end

	-- Outside the window, or already felled. Checked here as well as on the server so a swing at a
	-- sunken island does not spend a remote call to be refused.
	if not IsActive or (Health and Health <= 0) then
		return
	end

	local Distance = GetFlatDistance(Tree)
	if not Distance or Distance > (tonumber(MagicEventConfig.ChopRange) or 55) then
		return
	end

	-- Range is only a cheap early-out. These two are the real rules: you have to be standing on the
	-- island, and your swing has to actually reach the trunk.
	if not IsOnEventIsland(GetRoot()) then
		return
	end

	if not CanHitTrunk(Tree, GetRoot()) then
		return
	end

	-- Matched to the SWING cadence, not to the server's gate. One swing, one hit; the server allows a
	-- shorter interval and that gap absorbs jitter.
	local Now = os.clock()
	if Now - LastRequestClock < (tonumber(MagicEventConfig.HitRequestSeconds) or 0.45) then
		return
	end
	LastRequestClock = Now

	RequestHitRemote:FireServer()

	-- SHAKE ON YOUR OWN SWING, here, rather than on any health drop in the State handler.
	--
	-- That is where it used to be, and it meant EVERY player's swing shook EVERY player's camera -
	-- with no distance check at all, so someone chopping out at the island shook the screen of a player
	-- standing on their own beach 786 studs away.
	--
	-- Firing it here also makes it land on the swing instead of up to a tenth of a second later when
	-- the batched broadcast arrives, so the hit feels connected to the button.
	--
	-- The SOUND deliberately stays shared: it is parented to the tree and rolls off with distance, so
	-- hearing other people work on the boss is the point and cannot carry to your island.
	local Scale = Escalation(Health or 0, Total or 1)

	-- THE SHAKE'S ESCALATION IS CAPPED SEPARATELY from the particles' (v3.9.94). Both ride the same
	-- curve, but this fight runs nine minutes - letting the kick grow to 2.6x by the end is what made
	-- it a headache. The burst below still gets the full Scale.
	local ShakeScale = math.min(Scale, tonumber(MagicEventConfig.HitShakeEscalationMax) or 1.4)
	ShakeCamera(
		(tonumber(MagicEventConfig.HitShakeStuds) or 0.1) * ShakeScale,
		MagicEventConfig.HitShakeSeconds
	)

	-- Thrown from where YOU are standing, so the burst lands on the face you are chopping.
	local SwingFrom = GetRoot()
	if SwingFrom then
		PlayHitVfx(SwingFrom.Position, Scale)
	end
end

function MagicEventController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if MagicEventConfig.Enabled == false then
		return
	end

	-- BUILD STAMP [v3.9.100, temporary]. Printed the moment this controller starts.
	--
	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Folder = Communication:WaitForChild("GAME"):WaitForChild("MagicEvent")
		RequestHitRemote = Folder:WaitForChild("RequestHit")

		Folder:WaitForChild("State").OnClientEvent:Connect(function(NewHealth, NewTotal, Active, NewEndsAt)
			local Previous = Health
			local WasActive = IsActive
			local Known = Health ~= nil
			Health, Total = NewHealth, NewTotal
			IsActive = Active == true
			EndsAt = NewEndsAt

			-- THE SKY follows the window, so a player who joins mid-event gets it too.
			SetEventSky(IsActive)

			-- THE MUSIC follows the event rather than the island: it comes in when the event opens and
			-- hands back the moment it is over, whether that was a kill or the window running out. Only
			-- on the TRANSITION, or every broadcast would restart the fade.
			if IsActive ~= WasActive then
				SetEventMusic(IsActive)
			end

			-- THE RUMBLE only plays on the TRANSITION into an event, and only for someone who was
			-- already here to see it start. Without the Known guard, everyone joining mid-event would
			-- hear an island rise that happened minutes ago.
			if IsActive and not WasActive and Known then
				PlayRumble(MagicEventConfig.RiseSeconds)
			end

			UpdateHealth()
			UpdateTimer()
			UpdateVisibility()

			-- The hit sound plays on any DROP, not only on your own swing - the point of a shared boss
			-- is hearing that other people are working on it. Skipped when the health went UP, which is
			-- a new window rather than a hit.
			if Previous and NewHealth < Previous then
				local Tree = GetTree()
				local Part = Tree and Tree:FindFirstChildWhichIsA("BasePart", true)
				if Part then
					local Fraction = 1 - math.clamp(NewHealth / math.max(1, NewTotal), 0, 1)
					local From = tonumber(MagicEventConfig.HitPitchStart) or 0.92
					local To = tonumber(MagicEventConfig.HitPitchEnd) or 1.18
					PlaySound(
						MagicEventConfig.HitSoundName,
						Part,
						MagicEventConfig.HitSoundPitchVariance,
						From + (To - From) * Fraction
					)
				end
			end

			-- A NEW WINDOW. Health going UP is the only signal the client gets that the tree is back,
			-- so the model is restored here rather than waiting for a remote that does not exist.
			if Previous and NewHealth > Previous then
				SetTreeShown(true)
			end
		end)

		-- TOLD THE SERVER WE ARE LISTENING, with the State handler above already connected (v3.9.65).
		--
		-- The server syncs state on PlayerAdded, which fires long before this file has finished waiting
		-- on Communication and its four remotes - so that message arrives with nothing connected and
		-- Roblox drops it silently. Nothing recovered it either: the server's broadcast tick only sent
		-- when a hit had made the state dirty, so at a tree nobody was swinging at this client never
		-- learned the event was running and the health bar never appeared for the whole window.
		--
		-- Asking here, rather than trusting the join push, is the same fix OfflineEarningsController
		-- documents for the same failure.
		local ReadyRemote = Folder:FindFirstChild("Ready")
		if ReadyRemote then
			ReadyRemote:FireServer()
		else
			warn("[MagicEvent] Ready remote missing - the bar will not appear until somebody hits the tree")
		end

		-- The island going back down, announced by the server the moment the sink starts. Not derived
		-- from the Active flag: on a kill the event goes inactive immediately and the island does not
		-- move until the linger has run.
		Folder:WaitForChild("Sink").OnClientEvent:Connect(function(Seconds)
			PlayRumble(Seconds)
		end)

		Folder:WaitForChild("Felled").OnClientEvent:Connect(function(Board, LastName, Earned)
			-- A nil board is the server telling us the window SHUT with the tree still standing. A real
			-- kill always carries at least the player who landed the last hit.
			if not Board then
				return
			end

			PlayDestroyVfx()
			PlayFireworks()

			for _, Name in ipairs(MagicEventConfig.DestroySoundNames or {}) do
				-- Played on the TREE while it is still there. This runs before the sink, so there is
				-- still a part to hang them on and have them fall off with distance.
				local Tree = GetTree()
				local Part = Tree and Tree:FindFirstChildWhichIsA("BasePart", true)
				if Part then
					PlaySound(Name, Part, nil, 1)
				end
			end

			-- IT ACTUALLY BREAKS. Hidden AFTER the burst is spawned and the sounds are hung on it, so
			-- the explosion is what the eye follows rather than a tree blinking out of existence.
			SetTreeShown(false)

			-- THE LOOT BANNER, through RewardsController rather than a second banner of our own, so this
			-- looks like every other reward moment in the game. Nil for anyone who did not swing enough
			-- to qualify - they see the explosion, not a payout.
			--
			-- The server sends the whole list, already filtered to what actually landed in the inventory,
			-- so the banner cannot claim something a stack cap refused.
			local Rewards = (type(Earned) == "table") and Earned or nil

			if Rewards and #Rewards > 0 then
				pcall(function()
					RewardsController.ShowLoot(
						Rewards,
						MagicEventConfig.LootTitle or "Magical Mega Tree Destroyed!",
						tonumber(MagicEventConfig.LootHoldSeconds) or 5
					)
				end)
			end

		end)

		-- ButtonR2 alongside mouse and touch, the same swing input a normal tree takes. Without it the
		-- boss is simply unbeatable on a controller - the lesson the Mega Tree already learned.
		local function IsSwingInput(Input)
			if Input.UserInputType == Enum.UserInputType.MouseButton1
				or Input.UserInputType == Enum.UserInputType.Touch
			then
				return true
			end

			return Input.UserInputType == Enum.UserInputType.Gamepad1
				and Input.KeyCode == Enum.KeyCode.ButtonR2
		end

		UserInputService.InputBegan:Connect(function(Input, WasGameProcessed)
			if IsSwingInput(Input) and not WasGameProcessed then
				IsHolding = true
				TryHit()
			end
		end)

		UserInputService.InputEnded:Connect(function(Input)
			if IsSwingInput(Input) then
				IsHolding = false
			end
		end)

		RunService.Heartbeat:Connect(function()
			if IsHolding then
				TryHit()
			end
			UpdateVisibility()
		end)

		task.spawn(function()
			while true do
				task.wait(1)
				UpdateTimer()
			end
		end)
	end)
end

return MagicEventController
