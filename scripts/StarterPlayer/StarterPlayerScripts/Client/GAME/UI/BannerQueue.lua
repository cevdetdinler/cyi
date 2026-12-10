-- BannerQueue.luau
-- Serialises full-screen announcement banners so two can never be on screen at once.
--
-- The plot-unlock and material-unlock banners are both anchored top-centre and are triggered by
-- different systems that know nothing about each other, so without this they could overlap - buying
-- the sawmill plot and immediately processing a log is enough to collide them.
--
-- Entries run one at a time. When several are waiting, the LOWEST Priority runs first, so a plot
-- unlock always precedes a material unlock. Equal priorities keep insertion order.
--
-- A banner is not preempted once it has started; a newcomer waits its turn. That is deliberate -
-- cutting an announcement short to show another reads worse than a short wait.
--
-- API:
--   BannerQueue.Enqueue({
--       Priority = number,  -- lower runs first (see PRIORITY below)
--       Seconds  = number,  -- how long this banner occupies the screen, INCLUDING its fade out
--       Show     = function -- called when the slot opens; should not yield
--   })
--
-- PRIORITY
--   1 = plot unlock, 2 = material unlock. Kept here rather than in each caller's config so the
--   ordering between systems is readable in one place.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local BannerQueue = {}

BannerQueue.Priority = {
	-- A biome is the rarest of the three and reads as the headline, so it goes first when several are
	-- waiting - a Mega Tree plot can easily be a notable plot too.
	BiomeUnlock = 0,
	PlotUnlock = 1,
	MaterialUnlock = 2,

	-- Achievements sit below the three world unlocks. Earning one is a nice moment, but a plot or a
	-- material changes what the player can DO next, so those read first when both land together.
	AchievementUnlock = 3,

	-- LAST of the world announcements. The others are one-off milestones; this one fires every hour,
	-- so it must never push one of them down the queue just because it happened to land at the same
	-- moment.
	MysteryShop = 4,

	-- Lower still. A timed gift can be opened twelve times a day and is the player's OWN action, so it
	-- yields to every announcement the world makes at them.
	Loot = 5,
}

-- Breathing room between one banner leaving and the next arriving, so they read as separate events
-- rather than one swapping into the other.
local GAP_SECONDS = 0.35

-- ============================================================================================
-- SHARING THE TOP STRIP WITH THE PERSISTENT BARS (v3.9.269) [Marc: "we need to fix banner clipping
-- fully" -> banners overlapping each other, and covered by menus].
-- ============================================================================================
--
-- The one-shot banners below and the four persistent bars (friendship, meteor, magic, mega tree) are
-- all authored in the same top-centre slot - the bars at Y 0.04, the banners at 0.05-0.06 - so an
-- unlock during an event drew straight over the event bar.
--
-- The bars do NOT step aside: they used to hide while a banner showed, and that was removed because a
-- bar sometimes never came back (see MeteorEventController, "IT NEVER STEPS ASIDE ANY MORE"). So the
-- BANNER makes room instead: while it runs it is laid out just under the lowest visible bar, and sits
-- at its authored place when there is none. Re-checked every LAYOUT_TICK while it is up, so a bar
-- that appears mid-banner pushes it down too. Banners never set their own Position (they fade a
-- Content group), so the queue owning it cannot fight them.
--
-- Names rather than a registration API, because the banners and the bars are authored GameUI frames
-- that already have fixed names, and every banner caller would otherwise need editing.
BannerQueue.QueuedBannerNames = {
	"BiomeUnlockBanner", "PlotUnlockBanner", "MaterialUnlockBanner", "AchievementUnlockBanner",
	"MysteryShopBanner", "MagicEventBanner",
}
BannerQueue.TopBarNames = { "FriendshipBar", "MeteorEventBar", "MagicEventBar", "MegaTreeBar" }

-- Pixels between the bottom of a bar and the top of a banner pushed under it.
local BAR_GAP_PIXELS = 6
local LAYOUT_TICK = 0.2
-- A banner is never pushed lower than this fraction of the screen, whatever a bar contains.
local MAX_FLOOR_FRACTION = 0.35
-- A banner already on screen that has to move down glides rather than snaps.
local PUSH_TWEEN_SECONDS = 0.15

-- [Frame] = its authored Position, captured the first time it is laid out. Strong keys are fine: the
-- frames live for the session (GameUI is not reset on spawn) and there are six of them.
local Homes = {}

-- [Frame] = the push applied during its CURRENT showing. A showing only ever moves DOWN: the meteor
-- subtext disappears after 15s, and letting the banner jump back up while it is being read is worse
-- than the few pixels of extra gap. Cleared the moment the banner is hidden.
local ShowingPush = {}

local function GetGameUi()
	local Player = Players.LocalPlayer
	local Gui = Player and Player:FindFirstChildOfClass("PlayerGui")
	return Gui and Gui:FindFirstChild("GameUI")
end

-- Whether a descendant of a bar is actually drawn: itself and every frame up to the bar visible.
local function IsDrawn(Object, Bar)
	local Current = Object
	while Current and Current ~= Bar do
		if Current:IsA("GuiObject") and not Current.Visible then
			return false
		end
		Current = Current.Parent
	end
	return Current == Bar
end

-- The pixel Y below which a banner may sit: the bottom of the lowest VISIBLE, ON-SCREEN top bar plus a
-- gap, or nil when no bar is up. On-screen because the event bars slide to Y -0.28 before hiding.
--
-- INCLUDING WHAT HANGS OUT OF THE BAR. The meteor and magic bars carry a Subtext line ("Meteors are
-- falling on your island! ...") positioned BELOW the bar's own frame for the first seconds of an event;
-- measuring the frame alone put the banner's title straight through it. So every drawn descendant
-- counts - a handful of labels per bar.
local function TopBarFloor(GameUi)
	local Floor = nil
	for _, Name in ipairs(BannerQueue.TopBarNames) do
		local Bar = GameUi:FindFirstChild(Name)
		if Bar and Bar:IsA("GuiObject") and Bar.Visible and Bar.Position.Y.Scale >= 0 then
			local Bottom = Bar.AbsolutePosition.Y + Bar.AbsoluteSize.Y
			for _, Descendant in ipairs(Bar:GetDescendants()) do
				if Descendant:IsA("GuiObject") and IsDrawn(Descendant, Bar) then
					Bottom = math.max(Bottom, Descendant.AbsolutePosition.Y + Descendant.AbsoluteSize.Y)
				end
			end
			Floor = math.max(Floor or 0, Bottom + BAR_GAP_PIXELS)
		end
	end
	return Floor
end

-- Puts every queued banner at its authored place, or just under the top bars if they would overlap.
-- Cheap: six frames and four bars, a few property reads each.
--
-- THE RULES, each one an edge case it exists for:
--   * A HIDDEN banner always goes home. Otherwise a banner pushed during one event would still be
--     pushed the next time it showed with no bar up - or when shown outside the queue.
--   * Before Show (Initial) every banner is pre-placed, so the one about to appear is already in the
--     right spot on its first frame instead of appearing at home and jumping on the next tick.
--   * A VISIBLE banner only ever moves DOWN within one showing (ShowingPush), and glides when it does -
--     a bar arriving mid-banner pushes it, a subtext leaving does not pull it back up.
--   * The floor is capped at MAX_FLOOR_FRACTION of the screen, so nothing inside a bar can send a
--     banner halfway down.
function BannerQueue.Layout(Initial)
	local GameUi = GetGameUi()
	if not GameUi then
		return
	end

	local ParentTop = GameUi.AbsolutePosition.Y
	local ParentHeight = GameUi.AbsoluteSize.Y

	local Floor = TopBarFloor(GameUi)
	if Floor then
		Floor = math.min(Floor, ParentTop + ParentHeight * MAX_FLOOR_FRACTION)
	end

	for _, Name in ipairs(BannerQueue.QueuedBannerNames) do
		local Banner = GameUi:FindFirstChild(Name)
		if Banner and Banner:IsA("GuiObject") then
			local Home = Homes[Banner]
			if not Home then
				Home = Banner.Position
				Homes[Banner] = Home
			end

			local Push = 0
			if Floor then
				local HomeTop = ParentTop + Home.Y.Scale * ParentHeight + Home.Y.Offset
					- Banner.AnchorPoint.Y * Banner.AbsoluteSize.Y
				Push = math.max(0, math.ceil(Floor - HomeTop))
			end

			local Snap = true
			if Initial then
				ShowingPush[Banner] = Push
			elseif not Banner.Visible then
				ShowingPush[Banner] = nil
				Push = 0
			else
				local Previous = ShowingPush[Banner]
				if Previous then
					Push = math.max(Push, Previous)
					Snap = false
				end
				ShowingPush[Banner] = Push
			end

			local Want = UDim2.new(Home.X.Scale, Home.X.Offset, Home.Y.Scale, Home.Y.Offset + Push)
			if Banner.Position ~= Want then
				if Snap then
					Banner.Position = Want
				else
					TweenService:Create(Banner, TweenInfo.new(PUSH_TWEEN_SECONDS, Enum.EasingStyle.Quad,
						Enum.EasingDirection.Out), { Position = Want }):Play()
				end
			end
		end
	end
end

local Queue = {}
local IsRunning = false
local Sequence = 0

local function RunNext()
	if IsRunning then
		return
	end

	local Entry = table.remove(Queue, 1)
	if not Entry then
		return
	end

	IsRunning = true

	task.spawn(function()
		-- Laid out BEFORE it shows, so it appears in the right place rather than jumping on the next tick.
		pcall(BannerQueue.Layout, true)

		-- pcall so a broken banner cannot wedge the queue and silence every later announcement.
		local Ok, Err = pcall(Entry.Show)
		if not Ok then
			warn("[BannerQueue] banner failed to show: " .. tostring(Err))
		end

		-- Waited in LAYOUT_TICK steps rather than one sleep, so a bar arriving mid-banner moves it down.
		local Until = os.clock() + (tonumber(Entry.Seconds) or 3) + GAP_SECONDS
		while os.clock() < Until do
			task.wait(math.min(LAYOUT_TICK, math.max(0, Until - os.clock())))
			pcall(BannerQueue.Layout)
		end

		IsRunning = false
		RunNext()
	end)
end

-- IS A BANNER ON SCREEN RIGHT NOW, including the gap after it.
--
-- For PERSISTENT widgets that share this slot but cannot join the queue. The Magic Mega Tree banner
-- sits at the top of the screen for the whole fifteen minute event, so enqueuing it would block every
-- unlock, achievement and shop announcement for the duration. Instead it watches this and steps aside
-- while something one-shot is showing, then comes back.
--
-- True through the trailing GAP_SECONDS as well, so a persistent widget does not flash back for a
-- third of a second between two queued banners.
function BannerQueue.IsBusy()
	return IsRunning
end

function BannerQueue.Enqueue(Entry)
	if type(Entry) ~= "table" or type(Entry.Show) ~= "function" then
		return
	end

	Sequence += 1
	Entry.Sequence = Sequence
	table.insert(Queue, Entry)

	-- table.sort is not stable, so Sequence breaks ties and preserves insertion order within a
	-- priority. Without it two same-priority banners could swap places.
	table.sort(Queue, function(A, B)
		local APriority = tonumber(A.Priority) or 100
		local BPriority = tonumber(B.Priority) or 100
		if APriority ~= BPriority then
			return APriority < BPriority
		end
		return A.Sequence < B.Sequence
	end)

	RunNext()
end

return BannerQueue
