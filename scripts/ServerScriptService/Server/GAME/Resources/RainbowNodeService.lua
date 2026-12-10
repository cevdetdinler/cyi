-- RainbowNodeService.luau
-- Rolls nodes rainbow for owners of the RainbowResources gamepass.
--
-- CALLED WHENEVER A NODE APPEARS: when the plot is first built, when a new plot is bought, and every
-- time one finishes regrowing. ResourceNodeService owns all three moments and calls Consider on each.
--
-- THE SERVER DECIDES, and stamps IsRainbow. The client only paints what it is told, exactly as gilding
-- works - a client that chose its own rainbow nodes would be a client choosing its own 5x payouts.
--
-- API:
--   RainbowNodeService.Consider(Node)        roll this node, if it is eligible
--   RainbowNodeService.Count(Player)         how many that island currently has
--   RainbowNodeService.IsRainbow(Node)

local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RainbowNodeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("RainbowNodeConfig"))
local MarketInfo = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("MarketInfo"))

local RainbowNodeService = {}

local ATTRIBUTE = "IsRainbow"

-- Seeded once on the server. A per-node seed a client could influence would be a client fishing for
-- rainbow trees.
local Generator = Random.new()

-- Player -> { Owns = bool, At = os.clock() }
local PassCache = {}
local PASS_CACHE_SECONDS = 60

-- Player -> { StartedAt = os.clock(), Budget = 3..5 }
--
-- THE FIRST PASS IS CAPPED LOWER THAN THE ISLAND'S TOTAL. Every node on a big island rolling at 5% the
-- instant the plot builds hands out most of the twelve before the player has taken a step, and one
-- that is already there is one they never saw appear. The rest arrive on regrows while they play.
local InitialState = {}

local function GetInitial(Player)
	local Entry = InitialState[Player]
	if not Entry then
		local Low = math.max(0, math.floor(tonumber(RainbowNodeConfig.InitialMin) or 3))
		local High = math.max(Low, math.floor(tonumber(RainbowNodeConfig.InitialMax) or 5))

		Entry = {
			StartedAt = os.clock(),
			-- Rolled per player, so two islands do not open identically.
			Budget = Generator:NextInteger(Low, High),
		}
		InitialState[Player] = Entry
	end
	return Entry
end

local function OwnsPass(Player)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return false
	end

	local PassId = MarketInfo.Passes[RainbowNodeConfig.PassName]
	if not PassId then
		return false
	end

	local Entry = PassCache[Player]
	if Entry and (os.clock() - Entry.At) < PASS_CACHE_SECONDS then
		return Entry.Owns
	end

	-- A WEB CALL, and it can throw. A failure keeps the last known answer rather than silently
	-- switching the perk off for someone who paid for it.
	local Ok, Owns = pcall(function()
		return MarketplaceService:UserOwnsGamePassAsync(Player.UserId, PassId)
	end)

	if not Ok then
		return Entry and Entry.Owns or false
	end

	PassCache[Player] = { Owns = Owns == true, At = os.clock() }
	return Owns == true
end

-- Whose island a node sits on.
local function GetOwner(Node)
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	if not Plots then
		return nil
	end

	local Current = Node
	while Current and Current.Parent do
		if Current.Parent == Plots then
			return Players:FindFirstChild(Current.Name)
		end
		Current = Current.Parent
	end

	return nil
end

function RainbowNodeService.IsRainbow(Node)
	return typeof(Node) == "Instance" and Node:GetAttribute(ATTRIBUTE) == true
end

-- HOW MANY THAT ISLAND HAS, counted live rather than tracked.
--
-- A counter would have to be kept in step with every fell, regrow, plot purchase and rejoin, and any
-- one of those going wrong strands the cap at a wrong number forever. Walking the plot is cheap
-- because it only happens on a successful 5% roll.
function RainbowNodeService.Count(Player)
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(Player.Name)
	if not Plot then
		return 0
	end

	local Count = 0
	for _, Descendant in ipairs(Plot:GetDescendants()) do
		if Descendant:IsA("Model") and Descendant:GetAttribute(ATTRIBUTE) then
			Count += 1
		end
	end

	return Count
end

-- Rolls one node. Safe to call on anything - everything ineligible falls out here.
function RainbowNodeService.Consider(Node)
	if RainbowNodeConfig.Enabled == false then
		return false
	end

	if typeof(Node) ~= "Instance" or not Node:IsA("Model") or not Node.Parent then
		return false
	end

	-- Already rainbow: nothing to do. Already gold: left alone, because gilding pays 2x and rainbow
	-- pays 5x, and converting one into the other in either direction is a silent change to its worth.
	if Node:GetAttribute(ATTRIBUTE) then
		return false
	end
	if RainbowNodeConfig.SkipGold ~= false and Node:GetAttribute("IsGold") then
		return false
	end

	local Owner = GetOwner(Node)
	if not Owner then
		return false
	end

	-- THE GAMEPASS GATE. A non-owner's island never rolls, so there is nothing for them to see and be
	-- unable to benefit from.
	if not OwnsPass(Owner) then
		return false
	end

	local Chance = math.clamp(tonumber(RainbowNodeConfig.Chance) or 0, 0, 1)
	if Generator:NextNumber() >= Chance then
		return false
	end

	-- THE CAP, checked only after the roll succeeds. Counting first would walk the plot on every node
	-- that appears rather than on the one in twenty that actually won.
	--
	-- TWO CAPS, and which applies depends on how long this island has been up. Inside the opening window
	-- it is the initial budget - a handful - so the player arrives to a few and watches the rest turn up.
	-- After it, the full MaxAtOnce, filled by regrows over the session.
	local Initial = GetInitial(Owner)
	local Cap = math.max(0, math.floor(tonumber(RainbowNodeConfig.MaxAtOnce) or 12))

	local Window = math.max(0, tonumber(RainbowNodeConfig.InitialWindowSeconds) or 20)
	if (os.clock() - Initial.StartedAt) < Window then
		Cap = math.min(Cap, Initial.Budget)
	end

	if RainbowNodeService.Count(Owner) >= Cap then
		return false
	end

	Node:SetAttribute(ATTRIBUTE, true)
	return true
end

-- Called when a node is felled, so the rainbow is spent rather than surviving the chop. The next
-- regrow rolls again from scratch.
function RainbowNodeService.Clear(Node)
	if typeof(Node) == "Instance" and Node:GetAttribute(ATTRIBUTE) then
		Node:SetAttribute(ATTRIBUTE, nil)
	end
end

function RainbowNodeService.Start()
	Players.PlayerRemoving:Connect(function(Player)
		PassCache[Player] = nil
		InitialState[Player] = nil
	end)
end

return RainbowNodeService
