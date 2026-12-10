-- PlaylistController.lua
-- Client-side ambient playlist runner with tagged world regions and deploy fade support.
--
-- API:
--   local PlaylistController = require(Client.RIVET.Audio.PlaylistController)
--   PlaylistController.Start()
--   PlaylistController.SetPlaylistEnabled(PlaylistName, Enabled?)
--   PlaylistController.SetForced(PlaylistName?)
--   PlaylistController.CurrentPlaylist -> string
--
-- NOTES:
--   Playlist folders are read from SoundService.Playlists.
--   Region parts tagged "PlaylistRegion" should be named after the playlist they activate.

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Timer = require(Shared:WaitForChild("RIVET"):WaitForChild("Timing"):WaitForChild("Timer"))

local PlaylistController = {
	CurrentPlaylist = "Music",
}

local LocalPlayer = Players.LocalPlayer
local PlaylistsFolder = SoundService:FindFirstChild("Playlists")

local IsStarted = false
local PlaylistData = {}
local PlaylistSettings = {}
local ForcedPlaylist = nil
local VolumeMultiplier = 1
local ActiveFadeTween = nil

local RegionParams = OverlapParams.new()
RegionParams.FilterType = Enum.RaycastFilterType.Include
RegionParams.FilterDescendantsInstances = {}

local function GetPlaylistFolder(PlaylistName)
	if not PlaylistsFolder then
		return nil
	end

	return PlaylistsFolder:FindFirstChild(PlaylistName)
end

-- SHUFFLED, not alphabetical.
--
-- Sorting played the same eight tracks in the same order every session, which is very noticeable on a
-- game people leave running. This shuffles instead, and AdvancePlaylistIfNeeded only reshuffles once
-- the list is EXHAUSTED - so every track plays once before any repeats.
--
-- Sorted first so the shuffle starts from a stable order rather than whatever order GetChildren
-- happened to return, which makes a run reproducible if it ever needs debugging.
local function BuildSongList(PlaylistFolder)
	local SongNames = {}
	for _, Child in ipairs(PlaylistFolder:GetChildren()) do
		if Child:IsA("Sound") then
			table.insert(SongNames, Child.Name)
		end
	end

	table.sort(SongNames)

	-- Fisher-Yates.
	for Index = #SongNames, 2, -1 do
		local Swap = math.random(Index)
		SongNames[Index], SongNames[Swap] = SongNames[Swap], SongNames[Index]
	end

	return SongNames
end

local function StopAllTracks()
	if not PlaylistsFolder then
		return
	end

	for _, Descendant in ipairs(PlaylistsFolder:GetDescendants()) do
		if Descendant:IsA("Sound") and Descendant.Playing then
			Descendant:Stop()
		end
	end
end

-- Registers one playlist folder. Safe to call repeatedly: an already-registered playlist is left
-- alone, so re-registering cannot restart the track someone is listening to.
--
-- SPLIT OUT OF Start SO IT CAN BE RETRIED. Start scans the folders exactly once, and skips any whose
-- sound count is zero at that instant. Replication order is not guaranteed, so a playlist whose Sounds
-- had not arrived yet was skipped PERMANENTLY - there was no rescan anywhere. A 3-track playlist loses
-- that race far more easily than a 14-track one, which is why the event music never registered while
-- the main music always did.
local function RegisterPlaylist(PlaylistFolder)
	if not PlaylistFolder or not PlaylistFolder:IsA("Folder") then
		return false
	end

	if PlaylistData[PlaylistFolder.Name] then
		return true
	end

	local SongNames = BuildSongList(PlaylistFolder)
	if #SongNames == 0 then
		return false
	end

	PlaylistData[PlaylistFolder.Name] = {
		Index = 1,
		Time = tick(),
		Songs = SongNames,
	}

	PlaylistSettings[PlaylistFolder.Name] = PlaylistSettings[PlaylistFolder.Name] or {
		Enabled = true,
	}

	return true
end

local function GetCurrentSound()
	local Data = PlaylistData[PlaylistController.CurrentPlaylist]
	if not Data or type(Data.Songs) ~= "table" then
		return nil
	end

	local PlaylistFolder = GetPlaylistFolder(PlaylistController.CurrentPlaylist)
	if not PlaylistFolder then
		return nil
	end

	local SongName = Data.Songs[Data.Index]
	if type(SongName) ~= "string" then
		return nil
	end

	return PlaylistFolder:FindFirstChild(SongName)
end

local function ApplyVolumeMultiplier()
	local Sound = GetCurrentSound()
	if not Sound then
		return
	end

	local BaseVolume = Sound:GetAttribute("_BaseVolume")
	if type(BaseVolume) ~= "number" then
		BaseVolume = Sound.Volume
		Sound:SetAttribute("_BaseVolume", BaseVolume)
	end

	Sound.Volume = BaseVolume * VolumeMultiplier
end

local function SyncCurrentPlaylist()
	local Data = PlaylistData[PlaylistController.CurrentPlaylist]
	if not Data then
		return
	end

	local Sound = GetCurrentSound()
	if not Sound then
		return
	end

	StopAllTracks()

	local BaseVolume = Sound:GetAttribute("_BaseVolume")
	if type(BaseVolume) ~= "number" then
		BaseVolume = Sound.Volume
		Sound:SetAttribute("_BaseVolume", BaseVolume)
	end

	-- WHERE THE TRACK SHOULD BE, as if this playlist had been running all along. That is the point of
	-- Data.Time: swapping back to a playlist resumes it rather than restarting it.
	--
	-- BUT A PLAYLIST THAT HAS NEVER PLAYED HAS AN OFFSET OF THE ENTIRE SESSION. The event playlist is
	-- registered at startup and then sits idle for hours, so by the time it is forced the offset is far
	-- past the end of a two minute track. Seeking there starts the sound and instantly finishes it -
	-- the old track stops, nothing audible replaces it, and it reads as the swap silently failing.
	--
	-- Restarted from the top in that case, which is also what you want musically: an event playlist
	-- should open on the beginning of a track, not halfway through one.
	local Offset = tick() - Data.Time
	if Sound.TimeLength <= 0 or Offset >= Sound.TimeLength then
		Data.Time = tick()
		Offset = 0
	end

	Sound.Volume = BaseVolume * VolumeMultiplier
	Sound:Play()
	Sound.TimePosition = math.max(0, Offset)
end

local function FadeTo(TargetMultiplier)
	if ActiveFadeTween then
		ActiveFadeTween:Cancel()
		ActiveFadeTween = nil
	end

	local Proxy = Instance.new("NumberValue")
	Proxy.Value = VolumeMultiplier

	local Tween = TweenService:Create(Proxy, TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Value = TargetMultiplier,
	})
	ActiveFadeTween = Tween

	Proxy.Changed:Connect(function()
		VolumeMultiplier = Proxy.Value
		ApplyVolumeMultiplier()
	end)

	Tween.Completed:Connect(function()
		VolumeMultiplier = TargetMultiplier
		ApplyVolumeMultiplier()
		Proxy:Destroy()
		if ActiveFadeTween == Tween then
			ActiveFadeTween = nil
		end
	end)

	Tween:Play()
end

local function AdvancePlaylistIfNeeded(PlaylistName, Data)
	local PlaylistFolder = GetPlaylistFolder(PlaylistName)
	if not PlaylistFolder then
		return
	end

	local SoundName = Data.Songs[Data.Index]
	local Sound = type(SoundName) == "string" and PlaylistFolder:FindFirstChild(SoundName) or nil
	if not Sound then
		return
	end

	if Sound.TimeLength > 0 and Sound.IsPlaying == true and Sound.TimePosition < Sound.TimeLength then
		return
	end
	if #Data.Songs == 0 then
		return
	end

	local NewIndex = Data.Index + 1
	local Songs = Data.Songs

	if NewIndex > #Songs then
		-- RESHUFFLED at the end of the list, not looped.
		--
		-- Wrapping to index 1 replayed the same shuffled order for the whole session, so it was only
		-- random once. Rebuilding here means every track plays once per cycle and the order differs
		-- each time round. It also picks up tracks ADDED to the folder since the last cycle, so a new
		-- song appears without a rejoin.
		Songs = BuildSongList(PlaylistFolder)
		NewIndex = 1

		-- Never open a new cycle with the track that just finished, or a reshuffle can play the same
		-- song twice back to back - the one thing "no repeats" is supposed to prevent.
		if #Songs > 1 and Songs[1] == SoundName then
			Songs[1], Songs[#Songs] = Songs[#Songs], Songs[1]
		end
	end

	PlaylistData[PlaylistName] = {
		Index = NewIndex,
		Time = tick(),
		Songs = Songs,
	}

	if PlaylistController.CurrentPlaylist == PlaylistName then
		SyncCurrentPlaylist()
	end
end

local function ResolveRegionPlaylist()
	-- A FORCED PLAYLIST WINS BEFORE ANYTHING ELSE IS CONSIDERED.
	--
	-- This used to sit at the bottom, below a guard that returns early when the player has no
	-- HumanoidRootPart. So while dead, respawning or mid-cutscene a forced playlist was silently
	-- ignored, and SetForced did nothing however it was called. Forcing is not about where the player
	-- is standing, so it must not depend on them standing anywhere.
	if ForcedPlaylist and PlaylistData[ForcedPlaylist] then
		return ForcedPlaylist
	end

	local Character = LocalPlayer.Character
	local RootPart = Character and Character:FindFirstChild("HumanoidRootPart")
	if not RootPart then
		return PlaylistController.CurrentPlaylist
	end

	RegionParams.FilterDescendantsInstances = CollectionService:GetTagged("PlaylistRegion")
	local FoundParts = workspace:GetPartsInPart(RootPart, RegionParams)
	local FoundPlaylist = PlaylistData.Music and "Music" or PlaylistController.CurrentPlaylist

	for _, Part in ipairs(FoundParts) do
		local PlaylistName = Part.Name
		local Settings = PlaylistSettings[PlaylistName]
		if Settings and Settings.Enabled == true then
			FoundPlaylist = PlaylistName
		end
	end

	return FoundPlaylist
end

function PlaylistController.Start()
	if IsStarted then
		return
	end

	IsStarted = true

	if not PlaylistsFolder then
		return
	end

	for _, PlaylistFolder in ipairs(PlaylistsFolder:GetChildren()) do
		RegisterPlaylist(PlaylistFolder)
	end

	if not PlaylistData[PlaylistController.CurrentPlaylist] then
		for PlaylistName in pairs(PlaylistData) do
			PlaylistController.CurrentPlaylist = PlaylistName
			break
		end
	end

	LocalPlayer:GetAttributeChangedSignal("Deployed"):Connect(function()
		if LocalPlayer:GetAttribute("Deployed") == true then
			FadeTo(0)
		else
			FadeTo(1)
		end
	end)

	Timer.New(0.2):Connect(function()
		for PlaylistName, Data in pairs(PlaylistData) do
			AdvancePlaylistIfNeeded(PlaylistName, Data)
		end

		local RegionPlaylist = ResolveRegionPlaylist()
		if RegionPlaylist ~= PlaylistController.CurrentPlaylist and PlaylistData[RegionPlaylist] then
			PlaylistController.CurrentPlaylist = RegionPlaylist
			SyncCurrentPlaylist()
		end
	end)

	if LocalPlayer:GetAttribute("Deployed") == true then
		VolumeMultiplier = 0
	end

	SyncCurrentPlaylist()
	ApplyVolumeMultiplier()
end

function PlaylistController.SetPlaylistEnabled(PlaylistName, Enabled)
	if type(PlaylistName) ~= "string" or not PlaylistSettings[PlaylistName] then
		return
	end

	if Enabled == nil then
		Enabled = not PlaylistSettings[PlaylistName].Enabled
	end

	PlaylistSettings[PlaylistName].Enabled = Enabled == true
end

-- Forces a playlist regardless of region, or clears the override with nil.
--
-- APPLIED IMMEDIATELY. This used to set the variable and stop, leaving the 0.2s region poll to notice
-- - and it did not: SetForced("MagicEvent") ran, ForcedPlaylist was set, and CurrentPlaylist was still
-- "Music" a third of a second later, so the event music never played. Nothing had ever caught it
-- because with a single playlist registered the poll had nothing to switch BETWEEN.
--
-- Re-resolving here also means the caller can rely on the swap having happened when the call returns,
-- rather than sleeping and hoping.
-- Forces a playlist regardless of region, or clears the override with nil.
--
-- SETS CurrentPlaylist DIRECTLY rather than asking ResolveRegionPlaylist to agree.
--
-- Routing a force through the region resolver was the mistake: that function has a character guard, a
-- tagged-region sweep and a fallback to "Music", and a force could fall through any of them and end up
-- back on the playlist it was trying to leave. A force is not a question about where the player is
-- standing - it is an instruction.
--
-- The playlist is also RESTARTED from a fresh shuffle at index 1. Data.Time on an idle playlist is the
-- whole session, and SyncCurrentPlaylist seeks by tick() - Data.Time, so without this it would seek
-- past the end of the track and fall silent the moment it started.
function PlaylistController.SetForced(PlaylistName)
	if PlaylistName ~= nil and type(PlaylistName) ~= "string" then
		return
	end

	ForcedPlaylist = PlaylistName

	local Target = PlaylistName

	if Target then
		-- Registered on demand: the startup scan skips a folder whose Sounds have not replicated yet,
		-- and never rescans.
		RegisterPlaylist(GetPlaylistFolder(Target))

		if not PlaylistData[Target] then
			warn(string.format(
				"[PlaylistController] cannot force %q - no SoundService.Playlists folder by that "
					.. "name, or it holds no Sounds",
				tostring(Target)
			))
			ForcedPlaylist = nil
			return
		end
	else
		-- Handing control back: whatever the region would have chosen.
		Target = ResolveRegionPlaylist()
		if not PlaylistData[Target] then
			return
		end
	end

	PlaylistController.CurrentPlaylist = Target

	local Data = PlaylistData[Target]
	Data.Songs = BuildSongList(GetPlaylistFolder(Target))
	Data.Index = 1
	Data.Time = tick()

	SyncCurrentPlaylist()
end


return PlaylistController
