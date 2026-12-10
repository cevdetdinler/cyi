-- StarterPackService.luau
--
-- The one-time starter pack: two hours of PLAYTIME to buy it, and once bought it never comes back.
--
-- PLAYTIME, NOT WALL CLOCK. The profile banks seconds actually spent in the game, so leaving and
-- returning a week later resumes where the player left off. A wall-clock window would expire while
-- they were asleep, which punishes exactly the casual player the offer is aimed at.
--
-- Accrual mirrors RewardsService's: a five second loop, plus a top-up read before any decision that
-- depends on the number, so a player who buys at 1:59:58 is not refused for being four seconds short
-- of a tick.
--
-- Saved under GameStore key "Starterpack":
--   Playtime  number   seconds played, counted only while the offer is still live
--   Purchased boolean  set once, never cleared except by a data reset
--
-- API:
--   StarterPackService.Start()
--   StarterPackService.GrantPurchase(Player, ProductName) -> boolean
--   StarterPackService.GetState(Player) -> table
--   StarterPackService.ResetPlayer(Player)
--   StarterPackService.UnloadPlayer(Player)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local ServerFolder = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerFolder:WaitForChild("RIVET")

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local InventoryService = require(ServerFolder:WaitForChild("GAME"):WaitForChild("Inventory"):WaitForChild("InventoryService"))

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StarterpackConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("Starterpack" .. "Config"))

-- RESOLVED LAZILY, exactly as the event services resolve it, and for the same two reasons: this file
-- and TutorialService are both required at module scope by GameBootstrap, so a top-level require here
-- is a cycle waiting to happen; and the starter pack must not fail to load because onboarding moved.
--
-- A MISSING SERVICE MEANS "NOT IN A TUTORIAL", never "wait forever". That default is what keeps the
-- playtime fallback working on a build with no tutorial at all.
local CachedTutorialService = nil

local function GetTutorialService()
	if CachedTutorialService == nil then
		local GameFolder = ServerFolder:FindFirstChild("GAME")
		local Progression = GameFolder and GameFolder:FindFirstChild("Progression")
		local Module = Progression and Progression:FindFirstChild("TutorialService")
		CachedTutorialService = Module and require(Module) or false
	end
	return CachedTutorialService or nil
end

local function IsInTutorialNow(Player)
	local Service = GetTutorialService()
	if not Service or type(Service.IsInTutorial) ~= "function" then
		return false
	end

	local Ok, Result = pcall(Service.IsInTutorial, Player)
	return Ok and Result == true
end

local StarterPackService = {}

local StoreKey = StarterpackConfig.StoreKey or "Starterpack"
local AccrualSeconds = 5
local IsStarted = false

local Cache = {}
local LastTick = {}
local StateRemote = nil
local PurchasedRemote = nil

local function Blank()
	return { Playtime = 0, Purchased = false, AutoOpened = false }
end

-- Repairs rather than rejects, so a profile saved before a field existed still loads.
local function Normalize(Data)
	if type(Data) ~= "table" then
		return Blank()
	end

	Data.Playtime = math.max(tonumber(Data.Playtime) or 0, 0)
	Data.Purchased = Data.Purchased == true
	-- Missing on every profile saved before the auto-open existed, which is all of them - so it reads
	-- as false and those players get their one showing.
	Data.AutoOpened = Data.AutoOpened == true
	return Data
end

local function Save(Player, Data)
	Cache[Player] = Data
	GameStore.Set(Player, StoreKey, Data)
end

local function Load(Player)
	local Data = Cache[Player]
	if not Data then
		-- 30 second timeout: an untimed Get returns nil before the profile has loaded, and caching that
		-- nil would show the offer to someone who already bought it.
		Data = Normalize(GameStore.Get(Player, StoreKey, 30))
		Cache[Player] = Data
		LastTick[Player] = os.clock()
	end

	return Data
end

-- Banks the seconds since this player was last counted.
--
-- Called before every decision as well as on the loop, so the number is never up to five seconds stale
-- at the moment it matters.
local function AccrueOne(Player, Data)
	local Now = os.clock()
	local Last = LastTick[Player]
	LastTick[Player] = Now

	if not Last or not Data then
		return
	end

	-- THE CLOCK DOES NOT START UNTIL THE TUTORIAL IS OVER [Marc, v3.9.157: "start the counter for the
	-- starterpack banner after the tutorial"].
	--
	-- WITHOUT THIS THE OFFER COULD EXPIRE BEFORE IT WAS EVER VISIBLE. The window is fifteen minutes of
	-- playtime and onboarding runs about twenty, while the banner is hidden throughout it
	-- (TutorialConfig.HideWhileRunning lists StarterPackBanner) and the auto-open deliberately waits for
	-- the tutorial to finish. So a player who took the full twenty minutes had their whole window burn
	-- down behind a hidden banner and met a dead offer at the end of it.
	--
	-- RETURNING AFTER LastTick HAS ALREADY BEEN MOVED IS THE POINT: the tutorial's seconds are dropped
	-- rather than deferred, so they are not banked in one lump on the first tick afterwards. The fifteen
	-- minutes now starts, honestly, from the moment they stop being taught.
	--
	-- A build with no tutorial service answers false and counts from the start, as it always did.
	if IsInTutorialNow(Player) then
		return
	end

	-- Stops counting once the window is closed: a player still in the server hours later should not
	-- keep banking seconds against an offer that has expired.
	--
	-- Playtime is still banked while FORCED, so turning the flag off later leaves a real, honest number
	-- rather than a profile that thinks it has played nothing.
	if Data.Purchased or (not StarterpackConfig.ForceAvailable
		and Data.Playtime >= StarterpackConfig.DurationSeconds) then
		return
	end

	local Elapsed = math.clamp(Now - Last, 0, 60)
	Data.Playtime += Elapsed
end

local function Remaining(Data)
	-- Held at the full window while forced, so the countdown reads as a live offer rather than sitting
	-- at zero or ticking down to nothing during a test.
	if StarterpackConfig.ForceAvailable then
		return StarterpackConfig.DurationSeconds
	end

	return math.max(StarterpackConfig.DurationSeconds - Data.Playtime, 0)
end

local function IsAvailable(Data)
	if StarterpackConfig.ForceAvailable then
		-- Still respects a completed purchase: the offer is forced open, not the grant.
		return not Data.Purchased
	end

	return (not Data.Purchased) and Remaining(Data) > 0
end

-- STATE ------------------------------------------------------------------------------------------

-- Has this player earned their one automatic showing, and not had it yet?
--
-- Marks the profile as it answers, so it can only ever be true once. The alternative - waiting for the
-- client to say it opened - loses the flag entirely if that client drops, and then the panel opens
-- again on their next join.
--
-- TWO WAYS IN (v3.9.104). Force is the tutorial finishing, which is the intended trigger and needs no
-- playtime at all. Without it this is the FALLBACK timer, for a player who is not being shown a
-- tutorial - see the note in StarterpackConfig.
local function ShouldAutoOpen(Data, Player, Force)
	if Data.AutoOpened then
		return false
	end

	-- Only for someone who could actually act on it.
	if not IsAvailable(Data) then
		return false
	end

	if not Force then
		local After = tonumber(StarterpackConfig.AutoOpenSeconds)
		if not After or After <= 0 then
			return false
		end

		-- NOT WHILE THEY ARE STILL BEING TAUGHT. A new player passes five minutes of playtime long
		-- before they finish onboarding, so without this the timer would open the panel over the
		-- tutorial - which is the exact behaviour this version was asked to remove.
		if StarterpackConfig.AutoOpenOnTutorialFinish ~= false and IsInTutorialNow(Player) then
			return false
		end

		if Data.Playtime < After then
			return false
		end
	end

	Data.AutoOpened = true
	return true
end

-- Split out from GetState so the tutorial path can push a state with AutoOpen set WITHOUT going back
-- through ShouldAutoOpen - which, having just marked the profile, would now answer false and send the
-- one showing as a plain refresh.
local function BuildState(Data, Opening)
	return {
		Available = IsAvailable(Data),
		Purchased = Data.Purchased,
		Remaining = Remaining(Data),
		Contents = StarterpackConfig.Contents,
		ValueText = StarterpackConfig.ValueText,
		Product = StarterpackConfig.ProductName,
		AutoOpen = Opening == true,
	}
end

function StarterPackService.GetState(Player)
	local Data = Load(Player)
	AccrueOne(Player, Data)

	local Opening = ShouldAutoOpen(Data, Player, false)
	if Opening then
		-- Persisted immediately: the whole point of the flag is that it survives a crash.
		Save(Player, Data)
	end

	return BuildState(Data, Opening)
end

-- THE TUTORIAL FINISHING IS THE TRIGGER (Marc, v3.9.104).
--
-- Reached through TutorialService.OnFinished, which fires when onboarding is COMPLETED, when it is
-- SKIPPED, and when the server's safety timeout releases a player whose client never finished it. All
-- three are "this player is done being taught", which is the moment wanted here.
--
-- DELAYED PAST THE CELEBRATION. The tutorial holds its own finish banner and fires fireworks; opening a
-- shop panel on top of that reads as two things fighting.
local function OpenAfterTutorial(Player)
	if StarterpackConfig.AutoOpenOnTutorialFinish == false then
		return
	end

	local Delay = math.max(tonumber(StarterpackConfig.AutoOpenTutorialDelaySeconds) or 6, 0)

	task.delay(Delay, function()
		-- Re-checked after the wait rather than before it: they can leave, or buy the pack from the
		-- banner, in the seconds the celebration is playing.
		if not Player.Parent then
			return
		end

		local Data = Load(Player)
		AccrueOne(Player, Data)

		if not ShouldAutoOpen(Data, Player, true) then
			return
		end

		Save(Player, Data)

		if StateRemote and Player.Parent then
			StateRemote:FireClient(Player, BuildState(Data, true))
		end
	end)
end

local function PushState(Player)
	if StateRemote and Player.Parent then
		StateRemote:FireClient(Player, StarterPackService.GetState(Player))
	end
end

-- PURCHASE ---------------------------------------------------------------------------------------

function StarterPackService.GrantPurchase(Player, ProductName)
	if ProductName ~= StarterpackConfig.ProductName then
		return false
	end

	local Data = Load(Player)
	AccrueOne(Player, Data)

	-- Already owned. Refusing rather than granting twice: the receipt would otherwise hand out a
	-- second pack to anyone who managed to prompt it again.
	if Data.Purchased then
		warn("StarterPackService: " .. Player.Name .. " bought the starter pack twice")
		return false
	end

	-- Expired between the prompt opening and the receipt landing. Granted anyway: they paid, and the
	-- alternative is taking Robux for nothing over a few seconds of timing.
	if Remaining(Data) <= 0 then
		warn("StarterPackService: " .. Player.Name .. " completed a starter pack purchase after expiry, granting it")
	end

	local Granted = InventoryService.GrantRewards(Player, StarterpackConfig.Contents, "Starterpack")
	if not Granted then
		return false
	end

	-- Marked only AFTER the grant lands, so a failure leaves the pack still buyable.
	Data.Purchased = true
	Save(Player, Data)

	if PurchasedRemote and Player.Parent then
		PurchasedRemote:FireClient(Player, StarterpackConfig.Contents)
	end

	PushState(Player)
	return true
end

-- LIFECYCLE --------------------------------------------------------------------------------------

function StarterPackService.UnloadPlayer(Player)
	if typeof(Player) ~= "Instance" then
		return
	end

	local Data = Cache[Player]
	if Data then
		AccrueOne(Player, Data)
		GameStore.Set(Player, StoreKey, Data)
	end

	Cache[Player] = nil
	LastTick[Player] = nil
end

-- Drops the cache for a player who is STAYING, and tells their client.
--
-- MUST run AFTER the wipe, or it re-reads a profile that has not been cleared yet.
function StarterPackService.ResetPlayer(Player)
	if typeof(Player) ~= "Instance" then
		return
	end

	Cache[Player] = nil
	LastTick[Player] = nil

	if not Player.Parent then
		return
	end

	Load(Player)
	PushState(Player)
end

function StarterPackService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Starterpack")

	StateRemote = Folder:WaitForChild("State")
	PurchasedRemote = Folder:WaitForChild("Purchased")

	-- Registered here rather than at module scope so the lazy require happens after both services are
	-- loaded. TutorialService is SafeStarted before this one, but OnFinished only appends to a table -
	-- it does not care whether that service has Started yet.
	local Tutorial = GetTutorialService()
	if Tutorial and type(Tutorial.OnFinished) == "function" then
		Tutorial.OnFinished(OpenAfterTutorial)
	else
		warn("[StarterPackService] no TutorialService.OnFinished - the pack will fall back to "
			.. "AutoOpenSeconds of playtime")
	end

	Players.PlayerAdded:Connect(function(Player)
		task.spawn(function()
			Load(Player)
			PushState(Player)
		end)
	end)
	Players.PlayerRemoving:Connect(StarterPackService.UnloadPlayer)

	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(function()
			Load(Player)
			PushState(Player)
		end)
	end

	-- The accrual loop. Pushes state only when something a client can SEE has changed - the countdown
	-- is worked out client side from the last push, so a message every five seconds would be traffic
	-- for nothing.
	task.spawn(function()
		while true do
			task.wait(AccrualSeconds)

			for Player, Data in pairs(Cache) do
				if Player.Parent then
					local WasAvailable = IsAvailable(Data)
					AccrueOne(Player, Data)

					-- PUSHED WHEN THE AUTO-OPEN COMES DUE, as well as when the window closes.
					--
					-- Without this the panel would not appear until something else happened to push -
					-- a purchase, a rejoin - so "five minutes in" would really mean "whenever the next
					-- message happens to go out".
					--
					-- THE TUTORIAL PATH DOES NOT COME THROUGH HERE - it pushes itself the moment
					-- onboarding ends. This stays for the fallback timer only, and carries the same
					-- in-tutorial guard ShouldAutoOpen does, or it would push a state five minutes into
					-- onboarding whose AutoOpen the callee then correctly refuses - harmless, but it
					-- would look like the trigger firing and not working.
					local DueToOpen = tonumber(StarterpackConfig.AutoOpenSeconds)
						and tonumber(StarterpackConfig.AutoOpenSeconds) > 0
						and not Data.AutoOpened
						and IsAvailable(Data)
						and not (StarterpackConfig.AutoOpenOnTutorialFinish ~= false and IsInTutorialNow(Player))
						and Data.Playtime >= StarterpackConfig.AutoOpenSeconds

					if WasAvailable ~= IsAvailable(Data) or DueToOpen then
						Save(Player, Data)
						PushState(Player)
					end
				end
			end
		end
	end)

	-- Persisted on a slower loop, so a crash costs at most a minute of banked playtime rather than the
	-- whole session.
	task.spawn(function()
		while true do
			task.wait(60)
			for Player, Data in pairs(Cache) do
				if Player.Parent and IsAvailable(Data) then
					GameStore.Set(Player, StoreKey, Data)
				end
			end
		end
	end)
end

return StarterPackService
