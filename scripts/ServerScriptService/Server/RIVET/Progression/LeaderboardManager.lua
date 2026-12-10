-- LeaderboardManager.lua
-- Updates ordered leaderboards in the world.
--
-- THE FIRST-PLACE AVATAR WAS REMOVED IN 1.13.35 (Marc). The winner is still shown, by the
-- BillboardGui above each board - name, headshot and rank - which is a separate thing this module
-- only writes text and an image into.

local CollectionService = game:GetService("CollectionService")
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RivetFolder = (script:FindFirstAncestor("Server") or ServerScriptService):WaitForChild("RIVET")

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local LeaderboardConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("LeaderboardConfig"))

local LeaderboardManager = {}

local OrderedStores = {}
local IsStarted = false

-- THE LAST PAGE EACH DEFINITION FETCHED, so a board that appears between refreshes can be filled
-- from what is already known instead of waiting out the cycle or paying for a second round trip
-- (1.13.32). Up to UpdateRate seconds stale, which for a ranking is nothing.
local LastPages = {}

-- Which holders have had rows put on them. WEAK KEYS: a board leaves the world when its plot does,
-- and a strong table here would pin every board any server had ever seen. A re-cloned board is a new
-- Frame instance and so is correctly treated as unpainted.
local PaintedHolders = setmetatable({}, { __mode = "k" })

-- Set by PaintNew when it finds a board it cannot fill from cache; read by the sleeping loop.
local RefreshRequested = false

-- Guards a full pass so PaintNew cannot repaint a holder the loop is painting at that moment.
local IsPassRunning = false

-- A PaintNew that arrived DURING a pass, remembered so it can be honoured after it (1.13.39).
--
-- The guard above is right and stays; what was wrong is that hitting it threw the request away. A board
-- that appeared mid-pass was simply forgotten, and nothing brought it back until the next UpdateRate -
-- five minutes of a blank board.
--
-- AND THE OVERLAP IS NOT BAD LUCK, IT IS EVERY SERVER START. Start() runs its first pass immediately,
-- IsPassRunning is held for the whole of it (there is a task.wait() between boards, plus the DataStore
-- round trips), and that is exactly the window in which islands stream in carrying their boards. So on
-- a fresh server essentially every board arrived while the flag was up and was dropped.
local RepaintAfterPass = false

-- Accounts the game has asked to keep off its boards. See LeaderboardConfig.ExcludedUserIds.
local function IsExcluded(UserId)
	local List = LeaderboardConfig.ExcludedUserIds
	return type(List) == "table" and table.find(List, UserId) ~= nil
end

local function FormatValue(Definition, Value)
	if Definition.Formatter == "Duration" then
		return ValueFormatUtils.ToDMHS(Value)
	end
	return ValueFormatUtils.AddCommas(Value)
end

-- WHERE THE BOARDS ARE. Changed in RIVET 1.13.31.
--
-- A board used to be ONE model, looked up by name under workspace.Leaderboards. That assumed a board
-- exists once in the world, and a game whose boards are authored into buyable land does not work that
-- way: the model clones in with the tile that carries it, so six islands owning that tile means six
-- copies of the same board, all of which have to show the same global ranking. The old lookup found
-- one of them and left the rest permanently blank.
--
-- So discovery is by TAG, and which definition a board shows comes from an ATTRIBUTE rather than from
-- the model's name - which also means a board can be renamed without silently starting a fresh
-- OrderedDataStore under the new name.
--
-- Models under ReplicatedStorage are skipped: the authored templates carry the tag too, and painting
-- rows into a template would bake them into every copy cloned afterwards.
--
-- Returns { [Name] = { Definition = ..., Holders = { { Model, Screen, Holder }, ... } } }.
local function GetLeaderboardHolders()
	local Results = {}

	local Tag = LeaderboardConfig.Tag
	local NameAttribute = LeaderboardConfig.NameAttribute
	if type(Tag) ~= "string" or Tag == "" or type(NameAttribute) ~= "string" or NameAttribute == "" then
		return Results
	end

	for _, BoardModel in ipairs(CollectionService:GetTagged(Tag)) do
		if not BoardModel:IsDescendantOf(ReplicatedStorage) then
			local Name = BoardModel:GetAttribute(NameAttribute)
			local Definition = (type(Name) == "string") and LeaderboardConfig.Definitions[Name] or nil

			local Screen = BoardModel:FindFirstChild("Screen")
			local Holder = Screen
				and Screen:FindFirstChild("SurfaceGui")
				and Screen.SurfaceGui:FindFirstChild("Scroll")
				and Screen.SurfaceGui.Scroll:FindFirstChild("Hold")

			if Definition and Holder then
				local Entry = Results[Name]
				if not Entry then
					Entry = { Definition = Definition, Holders = {} }
					Results[Name] = Entry
				end

				table.insert(Entry.Holders, {
					Model = BoardModel,
					Screen = Screen,
					Holder = Holder,
				})
			end
		end
	end

	return Results
end

-- Paints ONE copy of a board from a page that has already been fetched.
--
-- Split out of UpdateWorldLeaderboard in RIVET 1.13.31 so that N copies of the same board cost N
-- paints and still only ONE round trip: the DataStore work stays in the caller, which runs it once
-- per definition no matter how many copies of that board are standing in the world.
-- THE NEWEST PAINT OF A HOLDER WINS (1.13.43). Holder -> the token of the paint allowed to add rows.
--
-- A paint clears the holder, then adds rows one at a time with a GetNameFromUserIdAsync YIELD per row,
-- and only marks PaintedHolders once it finishes. A second paint of the same holder started inside that
-- window (PaintNew seeing it still unpainted, or the pass arriving) cleared it too, and then BOTH loops
-- kept appending - every player listed twice until the next full pass five minutes later. Seen on the
-- live boards (Marc, 2026-09-24).
--
-- Each paint takes a fresh token; before every row it checks it still holds it and stops if not. The
-- newer paint's clear has already removed the older one's rows, so exactly one set remains.
local PaintTokens = setmetatable({}, { __mode = "k" })

local function PaintLeaderboardHolder(Definition, Info, CurrentPage)
	local Holder = Info.Holder
	local TemplateName = LeaderboardConfig.TemplateName or "Template"
	local Template = Holder:FindFirstChild(TemplateName)
	if not Template then
		return
	end

	local Token = {}
	PaintTokens[Holder] = Token

	for _, Child in ipairs(Holder:GetChildren()) do
		if Child:IsA("Frame") and Child.Name ~= TemplateName then
			Child:Destroy()
		end
	end

	for Index, Entry in ipairs(CurrentPage) do
		local UserId = Entry.key
		local Value = Entry.value
		local Username = "Loading"
		pcall(function()
			Username = Players:GetNameFromUserIdAsync(UserId)
		end)

		-- Superseded while that lookup yielded: the newer paint owns this holder now.
		if PaintTokens[Holder] ~= Token then
			return
		end

		local Panel = Template:Clone()
		Panel.Parent = Holder
		Panel.Visible = true
		Panel.LayoutOrder = Index
		Panel.Name = Username

		local ValueLabel = Panel:FindFirstChild("Value")
		local UsernameLabel = Panel:FindFirstChild("Username")
		local LocationLabel = Panel:FindFirstChild("Location")
		if ValueLabel then
			ValueLabel.Text = FormatValue(Definition, Value)
		end
		if UsernameLabel then
			UsernameLabel.Text = Username
		end
		if LocationLabel then
			LocationLabel.Text = "#" .. Index
		end

		if Index == 1 then
			Panel.BackgroundColor3 = Color3.fromRGB(255, 148, 16)
			local Attachment = Info.Screen:FindFirstChild("Attachment")
			local BillboardGui = Attachment and Attachment:FindFirstChild("BillboardGui")
			if BillboardGui then
				local UsernameText = BillboardGui:FindFirstChild("Username")
				local Icon = BillboardGui:FindFirstChild("Icon")
				if UsernameText then
					UsernameText.Text = Username
				end
				if Icon then
					task.spawn(function()
						local Thumbnail = Players:GetUserThumbnailAsync(UserId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size420x420)
						Icon.Image = Thumbnail
					end)
				end
			end
		elseif Index == 2 then
			Panel.BackgroundColor3 = Color3.fromRGB(135, 135, 135)
		elseif Index == 3 then
			Panel.BackgroundColor3 = Color3.fromRGB(255, 122, 56)
		end
	end

	-- Marked only on a completed paint - a holder that returned early for want of a template is still
	-- waiting for one, and must not be recorded as done.
	PaintedHolders[Holder] = true
end

-- Writes every online player's value, reads the top Count back, and paints every copy of the board.
local function UpdateWorldLeaderboard(Name, Entry)
	local Definition = Entry.Definition
	local Store = OrderedStores[Name]
	if not Store then
		return
	end

	for _, Player in ipairs(Players:GetPlayers()) do
		-- EXCLUDED ACCOUNTS NEVER REACH THE STORE (1.13.40).
		--
		-- OPTIONAL AND GAME-OWNED: a game whose LeaderboardConfig has no ExcludedUserIds ranks everybody,
		-- which is what every other game on RIVET does. Read as a plain array rather than through a helper
		-- so a config without one is simply a config without one, not an error.
		--
		-- THIS IS THE WRITE SIDE ONLY. Rows an excluded account already has stay until something removes
		-- them - see LeaderboardService.ClearPlayer in the game layer. Skipping the write alone would
		-- freeze an old rank on the board rather than take it off.
		if IsExcluded(Player.UserId) then
			continue
		end

		-- NO "or 0" HERE, and that is the whole point (1.13.33).
		--
		-- GameStore.Get returns nil when the profile has not loaded inside its wait, and nil means
		-- "could not read", NOT "has nothing". Defaulting it to zero wrote a zero over a returning
		-- player's real lifetime total: recoverable while they stayed online, since the next pass
		-- rewrites the true value, but permanent if they left before it - the store would keep the
		-- zero until they next played. A slow load is not hypothetical; DataStore requests queue.
		--
		-- Skipping the write leaves whatever was there last time, which is stale at worst.
		local Raw = GameStore.Get(Player, Definition.DataKey)
		if Raw ~= nil then
			local Value = math.round(tonumber(Raw) or 0)

			-- ZERO IS NOT A RANKING. Writing it puts everyone who has never earned anything onto the
			-- board tied at nothing, which is most of the board until a game has Count real players.
			-- They join the ranking the moment they earn something.
			if Value > 0 then
				pcall(function()
					Store:SetAsync(Player.UserId, Value)
				end)
			end
		end
	end

	local Pages = Store:GetSortedAsync(false, LeaderboardConfig.Count)
	local CurrentPage = Pages:GetCurrentPage()
	LastPages[Name] = CurrentPage

	for _, Info in ipairs(Entry.Holders) do
		-- Per COPY, so one board with a destroyed screen cannot cost the others their refresh.
		pcall(PaintLeaderboardHolder, Definition, Info, CurrentPage)
	end
end

-- Fills any board that has appeared since the last refresh, WITHOUT waiting for the next one.
--
-- WHY THIS EXISTS. The loop only looked for boards at the top of a cycle, so a board arriving at
-- second 10 of a 300 second cycle stood blank for the remaining 290 - and since boards can be
-- authored into buyable land, that is every board a joining player brings with their island. The
-- first pass of a fresh server runs before any island is built, so on a normal join every board was
-- guaranteed to be blank for most of five minutes.
--
-- COSTS NOTHING IN THE NORMAL CASE: it paints from the page already fetched. Only when there is no
-- cached page yet - the first player on a fresh server - does it ask the loop for a real pass, and
-- the loop is sleeping rather than busy, so that costs one cycle's work brought forward, not an
-- extra one.
--
-- Safe to call as often as the caller likes; a holder is painted once and then skipped.
function LeaderboardManager.PaintNew()
	if not IsStarted then
		return
	end

	-- DEFERRED, NOT DROPPED. The pass repaints every holder it knows about anyway, so all this has to do
	-- is make sure the pass is followed by a sweep for the ones that turned up while it was running.
	if IsPassRunning then
		RepaintAfterPass = true
		return
	end

	for Name, Entry in pairs(GetLeaderboardHolders()) do
		for _, Info in ipairs(Entry.Holders) do
			if not PaintedHolders[Info.Holder] then
				local Page = LastPages[Name]
				if Page then
					pcall(PaintLeaderboardHolder, Entry.Definition, Info, Page)
				else
					RefreshRequested = true
				end
			end
		end
	end
end

function LeaderboardManager.Start()
	if IsStarted then
		return
	end

	IsStarted = true
	for Name, Definition in pairs(LeaderboardConfig.Definitions) do
		OrderedStores[Name] = DataStoreService:GetOrderedDataStore(Definition.OrderedDataStoreKey)
	end

	task.spawn(function()
		while true do
			IsPassRunning = true
			local Holders = GetLeaderboardHolders()
			for Name, Info in pairs(Holders) do
				pcall(UpdateWorldLeaderboard, Name, Info)
				task.wait()
			end
			IsPassRunning = false

			-- Boards that appeared while the pass was running. FREE: the pages were fetched moments ago,
			-- so this paints from cache and costs no DataStore call. Cleared first, so a board arriving
			-- during the sweep itself sets the flag again rather than being lost to it.
			if RepaintAfterPass then
				RepaintAfterPass = false
				pcall(LeaderboardManager.PaintNew)
			end

			-- INTERRUPTIBLE SLEEP (1.13.32). Still UpdateRate between ordinary refreshes, but PaintNew
			-- can cut it short when a board has turned up that no cached page can fill. Polled rather
			-- than signalled to keep this a plain module with no instances of its own; one second is
			-- far below anything a player would notice against a five minute cycle.
			local Deadline = os.clock() + (tonumber(LeaderboardConfig.UpdateRate) or 300)
			while os.clock() < Deadline and not RefreshRequested do
				task.wait(1)
			end
			RefreshRequested = false
		end
	end)
end

return LeaderboardManager
