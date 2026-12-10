-- NO INTRO IN THE SOFT-SHUTDOWN WAITING ROOM (v3.9.208). The player is there for five seconds behind
-- SoftShutdownClient's restart screen; the bubble grid and the menu-art preload below are pure cost.
do
	local Ok, TeleportData = pcall(function()
		return game:GetService("TeleportService"):GetLocalPlayerTeleportData()
	end)
	if Ok and type(TeleportData) == "table" and TeleportData.IsTemporaryServer == true then
		script.Parent.Enabled = false
		return
	end
end

local TweenService = game:GetService("TweenService")
local Camera = workspace.CurrentCamera
local UI = script.Parent
local Icon = UI:WaitForChild("Icon")
local Transition = script.Parent.Transition
-- WAITS FOR THE VIEWPORT TO SETTLE, not merely to be non-zero.
--
-- Magnitude > 5 alone passes on an EARLY, PARTIAL size that the engine reports before the window has
-- finished sizing itself. The grid below is built ONCE from whatever is read here, so a short first
-- reading produced too few rows and the bubbles covered only the top of the screen. Intermittent
-- purely because it depended on whether this ran before or after the window settled.
--
-- Settled means unchanged across three consecutive frames. The deadline is a backstop: a viewport that
-- never stops changing should still get an intro rather than hanging here forever.
repeat wait() until Camera.ViewportSize.Magnitude > 5

local Settled = 0
local LastSize = Camera.ViewportSize
local SettleDeadline = os.clock() + 3
while Settled < 3 and os.clock() < SettleDeadline do
	task.wait()
	local Now = Camera.ViewportSize
	if Now == LastSize and Now.Magnitude > 5 then
		Settled += 1
	else
		Settled = 0
		LastSize = Now
	end
end

-- OVERSCANNED to two screens rather than one and a half. Even settled, the viewport can still change
-- after this - a phone rotating, a window dragged, the topbar appearing - and the grid cannot grow
-- once built. The extra rows are never seen and remove the whole class of "not enough bubbles".
local SizeX = Camera.ViewportSize.X*2
local SizeY = Camera.ViewportSize.Y*2

local ScaleValue = math.round(SizeX/22)

local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
-- REMOVED: local Communication = ReplicatedStorage:WaitForChild("Communication")
--
-- THE VARIABLE WAS NEVER READ. "Communication" appeared exactly once in this 386-line script - on
-- the line that declared it.
--
-- It was not free, though. This runs in ReplicatedFirst, whose entire purpose is to put the loading
-- screen up BEFORE the rest of the game replicates, and Communication's 169 instances arrive
-- somewhere among the 11,144 in ReplicatedStorage.Assets. So the loading screen held itself back on a
-- replication wait for a value it never used, on exactly the slow clients that most need the screen
-- to appear at once.
--
-- This is the "Infinite yield possible on WaitForChild - ReplicatedStorage:WaitForChild(
-- "Communication")" warning in the live error list. The 11 logged are only the times the wait passed
-- FIVE SECONDS - every shorter delay costs the same and is never reported, so the count understates
-- it badly.
--
-- Anything added here later that does need a remote should wait for it at the point of use, inside
-- the function that needs it, not at the top of the file.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
-- LOOKED UP WHEN A SOUND PLAYS, NOT WAITED FOR HERE.
--
-- This used to be `local SFX = SoundService:WaitForChild("SFX")` at the top of the file - the same
-- mistake as the Communication wait removed in v3.9.175. This script runs from ReplicatedFirst, before
-- the rest of the game has replicated, so on a slow client that line held up EVERYTHING below it: the
-- icon, the ding, the bubbles. A live log showed "Infinite yield possible on
-- SoundService:WaitForChild("SFX")" at this line - over five seconds of blank loading screen, spent
-- BEFORE the load timer below even starts, so none of it showed in "Client loaded in".
--
-- Nothing here needs the folder that early: the hover and click sounds only play once a button is
-- touched, and the ding waits for itself, off the main thread.
local function GetSFX()
	return SoundService:FindFirstChild("SFX")
end

function Buttonize(Detect,Object,Scale)
	
	local OriginalSize = Object.Size
	local IsHovering = false
	Detect.MouseEnter:Connect(function()
		IsHovering = true
		local SFX = GetSFX()
		local HoverSound = SFX and SFX:FindFirstChild('Hover')
		if HoverSound then HoverSound:Play() end
		Object:TweenSize(UDim2.new(OriginalSize.X.Scale*(Scale or 1.1),0,OriginalSize.Y.Scale*(Scale or 1.1),0),Enum.EasingDirection.Out,Enum.EasingStyle.Back,.1,true)
	end)
	Detect.MouseLeave:Connect(function()
		IsHovering = false
		Object:TweenSize(OriginalSize,Enum.EasingDirection.Out,Enum.EasingStyle.Back,.1,true)
	end)
	Detect.MouseButton1Click:Connect(function()
		local SFX = GetSFX()
		local ClickSound = SFX and SFX:FindFirstChild('Click')
		if ClickSound then ClickSound:Play() end
		Object:TweenSize(UDim2.new(OriginalSize.X.Scale*.9,0,OriginalSize.Y.Scale*.9,0),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.1,true)
		task.wait(.1)
		if IsHovering then
			Object:TweenSize(UDim2.new(OriginalSize.X.Scale*(Scale or 1.1),0,OriginalSize.Y.Scale*(Scale or 1.1),0),Enum.EasingDirection.Out,Enum.EasingStyle.Back,.1,true)
		else
			Object:TweenSize(UDim2.new(OriginalSize.X.Scale*(1),0,OriginalSize.Y.Scale*(1),0),Enum.EasingDirection.Out,Enum.EasingStyle.Back,.1,true)
		end
	end)
end

-- THE CURTAIN SWALLOWS CLICKS [Marc, v3.9.138: "in the tblox loading screen you should not be able to
-- click the stuff behind it"].
--
-- UI.InputBlocker is an authored full-screen TextButton. It has to be a BUTTON: the screen is already
-- covered edge to edge by the bubble Frames below, but a Frame with Active = false does not sink input,
-- so every click passed straight through the curtain into whatever HUD button happened to be under it.
--
-- AUTHORED RATHER THAN CREATED HERE, on purpose. This script does not run until the viewport has
-- settled - up to three seconds of `task.wait()` above - and the curtain is on screen for all of it. A
-- blocker made in code would leave exactly that window clickable, which is the part of the load where
-- the player is most likely to be jabbing at the screen.
--
-- It sits at ZIndex 9998, under Button (9999) and its ActualButton (10001), so the one thing they ARE
-- meant to press still works. Nothing needs to clean it up: UI:Destroy() at the end takes it too.
local Button = UI.Button
Buttonize(Button.ActualButton,Button)

game.StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Chat,false)

local Inset = GuiService:GetGuiInset()

Transition.Position = UDim2.new(.5,0,.5,-Inset.Y)

local Order = {}

Transition.UIGridLayout.CellSize = UDim2.fromOffset(ScaleValue,ScaleValue)

for X = 1,math.ceil(SizeX/ScaleValue) + 3 do
	for Y = 1,math.ceil(SizeY/ScaleValue) + 3 do
		local Bubble = script.Bubble:Clone()
		Bubble.Parent = Transition
		Bubble.BackgroundTransparency = 1
		Bubble.LayoutOrder = #Order

		table.insert(Order,Bubble)
	end
end

table.sort(Order,function(A,B)
	return (A.AbsolutePosition).Magnitude < (B.AbsolutePosition).Magnitude
end)


for _,v in pairs(Transition:GetChildren()) do
	if v:IsA("Frame") then
		v.LayoutOrder = table.find(Order,v)
	end
end

local Speed = 7


for _,v in pairs(Order) do
	v.BackgroundTransparency = 0
	v.UIScale.Scale = 1.5
end	

UI.Init.Visible = true

-- THE LOGO NO LONGER HOLDS THE LOAD UP (v3.9.577) [Marc: "look at why our ptr is very low & qptr as well and
-- improve it drastically"]. The fixed waits here added up to 5.3 seconds BEFORE the preload began or Skip
-- appeared, on every join, and all of it counts against the 60-second first-play bounce window. The new-player
-- playtest timed the whole screen at 7.7 s in Studio with nothing left to download. Now 1.4 s: the logo still
-- plays, it just stops being a queue. Was wait(3), wait(.5), wait(1.3), wait(.5).
wait(.4)
TweenService:Create(UI.Init,TweenInfo.new(.25),{TextTransparency = 1}):Play()
TweenService:Create(UI.Init.UIStroke,TweenInfo.new(.25),{Transparency = 1}):Play()


-- CAPPED, because this one image used to be able to hold back the Skip button on a slow connection. A logo
-- that arrives late pops in; a player staring at a blank screen leaves.
local ContentProvider = game:GetService("ContentProvider")
local IconReady = false
task.spawn(function()
	ContentProvider:PreloadAsync({
		Icon
	})
	IconReady = true
end)
local IconWaitStart = os.clock()
repeat task.wait() until IconReady or os.clock() - IconWaitStart > 1

wait(.1)

Icon.Visible = true
Icon.Size = UDim2.new()
Icon:TweenSize(UDim2.fromScale(.65,.65),Enum.EasingDirection.Out,Enum.EasingStyle.Elastic,1,true)
-- On its own thread with a short cap, so a sound that has not arrived yet can delay only itself. Past
-- a second the ding would land out of step with the icon it belongs to, so it is skipped instead.
task.spawn(function()
	local SFX = SoundService:WaitForChild("SFX", 1)
	local Ding = SFX and SFX:WaitForChild("IntroDing", 1)
	if Ding then
		Ding:Play()
	end
end)
local Positions = {
	UDim2.fromScale(.3,.3),
	UDim2.fromScale(.284,.6),
	UDim2.fromScale(.7,.34),
	UDim2.fromScale(.24,.76),
	UDim2.fromScale(.45,.32),
	UDim2.fromScale(.612,.76)
}

for i = 1,6 do
	local Effect = UI:WaitForChild("Effect"):Clone()
	Effect.Parent = UI
	Effect.Visible = true
	Effect.Name = "ActiveEffect"
	Effect.Size = UDim2.fromScale(.1,.1)
	Effect:TweenSizeAndPosition(UDim2.new(),Positions[i],Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.84,true)
	game:GetService("Debris"):AddItem(Effect,.65)
end

wait(.7)

Icon:TweenPosition(UDim2.fromScale(.5,.35),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.5,true)

wait(.25)

local Start = tick()

local Continue = false
-- PORTED: this game keeps its icons in Shared.CONFIG.Content.ItemCatalog, not a Modules.ItemData.
-- The original WaitForChild("Modules") would have YIELDED FOREVER here - the intro freezes with the
-- icon on screen and never hands over to the game.
local ItemCatalog = require(ReplicatedStorage
	:WaitForChild("Shared")
	:WaitForChild("CONFIG")
	:WaitForChild("Content")
	:WaitForChild("ItemCatalog"))

local Icons = Instance.new("Folder")
for _,v in pairs(ItemCatalog.Items) do
	if v.Image then
		local Decal = Instance.new("Decal")
		Decal.Texture = v.Image
		Decal.Parent = Icons
	end
end




local Loaded = UI:WaitForChild("Loaded")
-- PORTED: Modules.Format does not exist here either, so the comma formatting is inline.
local function AddCommas(Number)
	local Text = tostring(Number)
	local Result = Text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (Result:gsub("^,", ""))
end
local Done = UI:WaitForChild("Done")

Loaded.Visible = true
TweenService:Create(Loaded,TweenInfo.new(.5),{TextTransparency = 0}):Play()
TweenService:Create(Loaded.UIStroke,TweenInfo.new(.5),{Transparency = 0}):Play()
Button.Position = UDim2.fromScale(.5,1.2)
Button.Visible = true
Button:TweenPosition(UDim2.fromScale(.5,.8),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.2,true)

task.spawn(function()
	local Count = 0

	-- THE UI ITSELF IS PRELOADED TOO.
	--
	-- Roblox resolves an image the first time it is SHOWN, and every menu in the game ships hidden - so
	-- the inventory, the merchant cards and the boost icons all fetched their art on first open and
	-- flashed blank for a frame. The item icons below were already covered; the FRAMES holding them were
	-- not, and neither was anything drawn by the UI rather than the catalog.
	--
	-- Waited for rather than assumed: this runs from ReplicatedFirst, which is before StarterGui has
	-- been copied into the player. A screen that never turns up is passed over rather than erroring, so
	-- it costs its preload and not the intro.
	local ToLoad = {
		Icons,
	}

	-- Fetched AFTER the player is already in the game - see the GameUI/RivetUI split below.
	local Deferred = {}

	-- SOUNDS, MINUS THE MUSIC [v3.9.93, Marc: "first time joining it took a really long time to load
	-- ... after rejoining it loaded really quick"].
	--
	-- This used to hand PreloadAsync the WHOLE OF SoundService, which meant every track of every
	-- playlist had to finish downloading before a new player was allowed into the game. PreloadAsync
	-- waits for an audio asset in full, and music files are orders of magnitude bigger than icons.
	--
	-- MEASURED on this place:
	--   before   2,948 seconds of audio - forty-nine minutes - across 98 sounds
	--   after      267 seconds across 75 sounds
	-- which is 91% of the audio payload off the critical path. The 23 dropped are the 20 playlist
	-- tracks, the ambience bed, and the two longest SFX (CutsceneAmbience 190s, Rumble 117s).
	--
	-- THAT ASYMMETRY IS THE WHOLE REPORT. A first join pays for all of it; a rejoin finds it cached
	-- and flies, which is exactly what was described.
	--
	-- MUSIC IS SAFE TO STREAM. PlaylistController fades between tracks and nothing cuts to one
	-- instantly, so a track that is still arriving is inaudible rather than missing. SHORT SFX ARE
	-- KEPT deliberately: a chop or a click that does not play on the first swing of a session is the
	-- same class of defect this preload exists to prevent, and they are tiny.
	--
	-- FILTERED BY STRUCTURE, NOT BY TimeLength. TimeLength reads 0 for a sound that has not loaded
	-- yet, which on a cold client is all of them - so a length test would keep everything and quietly
	-- do nothing. Folder and name are known before anything is fetched.
	--
	-- AND NOT BY `Looped` EITHER, which is the tidier-looking rule and was measured to be worse. The
	-- long SFX here are one-shots, not loops: Rumble runs 116.9s with Looped = false, so a Looped test
	-- keeps it. Measured both - name list 267s with a 43s longest, Looped rule 380s with a 117s
	-- longest. The explicit list wins, so it stays explicit.
	--
	-- ADD TO SkipSounds when a clip is long AND not needed in the opening minutes. Windmill and Drill
	-- are machine loops on late-game buildings; a new player has neither.
	local SkipSoundFolders = { Playlists = true, Ambience = true }
	local SkipSounds = {
		CutsceneAmbience = true,
		Rumble = true,
		Windmill = true,
		Drill = true,
	}

	for _, Folder in ipairs(game:GetService("SoundService"):GetChildren()) do
		if not SkipSoundFolders[Folder.Name] then
			for _, Descendant in ipairs(Folder:GetDescendants()) do
				if Descendant:IsA("Sound") and not SkipSounds[Descendant.Name] then
					table.insert(ToLoad, Descendant)
				end
			end
		end
	end

	local LocalPlayer = game:GetService("Players").LocalPlayer
	local PlayerGui = LocalPlayer and LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if PlayerGui then
		-- RIVETUI BLOCKS, GAMEUI DOES NOT, and that split is measured rather than guessed.
		--
		-- EVERY frame in GameUI that holds an image is authored Visible = false - all 37 of them, 85
		-- unique image ids - and NOT ONE of those ids appears in anything on screen at spawn. It is menu
		-- art: the exclusive shop's 30, the merchant's 19, the recipe picker's 9. None of it can be seen
		-- until a menu is opened, which is many seconds away at the very earliest.
		--
		-- RivetUI is the HUD and IS on screen immediately, so it stays on the blocking path.
		--
		-- WHY THIS IS THE LEVER. Measured on a real client (old Android, V2908): 22.35 seconds to finish
		-- the preload, across about 236 assets - roughly 95ms each, which is what serial fetching looks
		-- like on a phone. There is no fat asset left to trim: v3.9.93 already cut the audio and it is
		-- down to 190 seconds across 73 clips with the longest at 5.6s. The ONLY thing that moves this
		-- number is fewer assets before handover.
		--
		-- The risk this trades against is the one the preload exists to prevent - a menu resolving its
		-- art on first open and flashing blank. It is a good trade here: the deferred fetch starts
		-- immediately, runs while the player is still reading the plot-loading screen, and a menu opened
		-- before it finishes simply behaves as it did before any of this preload existed.
		local RivetUI = PlayerGui:WaitForChild("RivetUI", 10)
		if RivetUI then
			table.insert(ToLoad, RivetUI)
		end

		local GameUI = PlayerGui:WaitForChild("GameUI", 10)
		if GameUI then
			table.insert(Deferred, GameUI)
		end

		-- IMAGES HELD IN ATTRIBUTES, which the sweep above cannot see.
		--
		-- PreloadAsync reads image PROPERTIES off instances, so an id parked in an attribute - a button's
		-- pressed variant, say - is invisible to it and gets fetched on the first press of the session.
		-- That is the one frame of blank this whole preload exists to avoid, just moved to the click.
		--
		-- Wrapped in throwaway Decals, exactly as the item icons above are.
		local Extra = Instance.new("Folder")
		local Seen = {}
		for _, Descendant in ipairs(PlayerGui:GetDescendants()) do
			local Pressed = Descendant:GetAttribute("PressedImage")
			if type(Pressed) == "string" and Pressed ~= "" and not Seen[Pressed] then
				Seen[Pressed] = true
				local Decal = Instance.new("Decal")
				Decal.Texture = Pressed
				Decal.Parent = Extra
			end
		end
		if #Extra:GetChildren() > 0 then
			table.insert(ToLoad, Extra)
		end
	end

	ContentProvider:PreloadAsync(ToLoad, function(AssetID, Status)
		Count += 1

		Loaded.Text = AddCommas(Count).." Assets Loaded"
	end)

	-- THE MENU ART, off the critical path. Spawned rather than awaited, so it overlaps the Done tween,
	-- the handover and the plot wait instead of adding to any of them. Nothing reads its result.
	--
	-- pcall'd because a failed fetch here must never be able to strand the intro - by this point the
	-- player is being handed into the game and the worst case is a menu that resolves its own art on
	-- first open, exactly as it did before the preload existed.
	if #Deferred > 0 then
		task.spawn(function()
			pcall(function()
				ContentProvider:PreloadAsync(Deferred)
			end)
		end)
	end
	
	Icons:Destroy()

	Done.Visible = true
	TweenService:Create(Done,TweenInfo.new(.5),{TextTransparency = 0}):Play()
	TweenService:Create(Done.UIStroke,TweenInfo.new(.5),{Transparency = 0}):Play()
	wait(.3)
	
	Continue = true
end)

Button.ActualButton.MouseButton1Click:Once(function()
	Continue = true
end)

-- NOBODY WAITS MORE THAN THIS FOR THE PRELOAD (v3.9.577). It was measured at 22.35 seconds on an old Android
-- (see "WHY THIS IS THE LEVER" above), and a phone player does not know Skip does no harm. Past the cap they go
-- in exactly as if they had pressed Skip themselves: a late asset resolves on its own, as it always has on that
-- path. The cap only ever shortens the wait - game:IsLoaded() and the plot still gate the handover below.
local PreloadCapSeconds = 6
task.delay(PreloadCapSeconds, function()
	Continue = true
end)

repeat wait() until game:IsLoaded()
-- print, not warn (v3.9.249): a warn is a WARNING in the live error report, and these two timings
-- were filling it with one row per player join.
print("Client loaded in",tick() - Start)
repeat wait() until Continue
print("Client loaded all assets in",tick() - Start)
Button:TweenPosition(UDim2.fromScale(.5,1.1),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.3,true)

Loaded.Text = "Waiting for plot to load..."
local Timer = 0
local Last = tick()
repeat task.wait()
	Timer += tick() - Last
	Last = tick()
	local Output = "Waiting for plot to load"
	for i = 1,math.floor(Timer,3) do
		Output..="."
	end
	if Timer >= 4 then
		Timer = 0
	end
	Loaded.Text = Output	
until game.Players.LocalPlayer:GetAttribute("PlotLoaded") and game.Players.LocalPlayer.Character

Icon:TweenSize(UDim2.new(),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.3,true)
TweenService:Create(Done,TweenInfo.new(.3),{TextTransparency = 1}):Play()
TweenService:Create(Loaded,TweenInfo.new(.3),{TextTransparency = 1}):Play()
TweenService:Create(Loaded.UIStroke,TweenInfo.new(.3),{Transparency = 1}):Play()
TweenService:Create(Done.UIStroke,TweenInfo.new(.3),{Transparency = 1}):Play()
wait(.3)
Button.Visible = false
Icon.Visible = false

-- THE CURTAIN STOPS SWALLOWING INPUT HERE, NOT AT UI:Destroy() [v3.9.220, Marc: "when they load in
-- first i think there is like a 2 second window where they can't move or interact"].
--
-- The island is ready and the bubbles are about to shrink off it, but the blocker used to stay up
-- through the whole shrink and the second after it - ~1.7s of eaten taps on a screen that already
-- looked playable. On mobile that included the thumbstick. The bubbles are plain Frames and do not
-- sink input, so dropping the blocker is all it takes.
local InputBlocker = UI:FindFirstChild("InputBlocker")
if InputBlocker then
	InputBlocker.Visible = false
end

game.StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Chat,true)

local C = 0
for _,v in pairs(Order) do
	v.BackgroundTransparency = 0
	v.UIScale.Scale = 1.5
	TweenService:Create(v.UIScale,TweenInfo.new(.4),{Scale = 0}):Play()
	C += 1
	if C%Speed == 0 then
		game["Run Service"].Stepped:Wait()
	end
end		


-- JUST LONG ENOUGH FOR THE LAST BUBBLE'S 0.4s SHRINK [v3.9.220]. Was a flat second; the tutorial waits
-- for this UI to be destroyed, so every extra moment here was a moment before "Chop a tree" appeared.
wait(.45)

-- FUNNEL: THE PLAYER IS PAST THE LOADING SCREEN [v3.9.220].
--
-- "Loaded in" fires when PlayerGui is up, which is BEFORE this whole screen - preload, the button,
-- "Waiting for plot to load" - so the drop to ChopTree could not tell a player who quit loading from
-- one who quit chopping. The server only counts it for players the tutorial is for.
--
-- FIRED BEFORE UI:Destroy(), NOT AFTER IT: UI is this script's own parent, so destroying it ends the
-- script and anything still waiting would never resume. FindFirstChild rather than WaitForChild because
-- game:IsLoaded() was waited on above - ReplicatedStorage is fully here - and a missing remote must be
-- skipped, not hang the curtain. Authored remote, never created here.
local Communication = game:GetService("ReplicatedStorage"):FindFirstChild("Communication")
local GameFolder = Communication and Communication:FindFirstChild("GAME")
local TutorialFolder = GameFolder and GameFolder:FindFirstChild("Tutorial")
local IntroDone = TutorialFolder and TutorialFolder:FindFirstChild("IntroDone")
if IntroDone then
	IntroDone:FireServer()
end

UI:Destroy()

_G.IntroCompleted = true
