-- ResourceNodeService.luau
-- Server-authoritative resource node system. Owns node hit state, material granting, regrow
-- timing, and tool equipping. Never touches visuals/tweens - clients render feel by watching the
-- authoritative "ResourceState" attribute this service sets on each node (see the client controllers).
--
-- WORLD CONTRACT
--   Nodes are Models tagged "<TagPrefix><NodeName>" (CollectionService), placed on plots. This
--   service tracks every catalog tag (including nodes spawned later when a plot is bought) and
--   seeds each with:
--     Attribute "ResourceState" (number 0..MaxState)  -- 0 = full; authoritative hit state
--     Attribute "LastChopDir"   (Vector3)             -- unit dir chopper->node, so clients tilt away
--     Attribute "ResourceHitLockUntil" (number)       -- shared per-node hit debounce
--     Attribute "ResourceRegrowToken"  (number)       -- shared regrow cancellation token
--     Attribute "ResourceRegrowing" (true|nil)        -- set while the node is stepping back to full
--   Increasing ResourceState = a hit; decreasing it = a regrow step. Clients animate both.
--
-- REMOTES (pre-created under Communication.GAME.Resources):
--   RequestChop (RemoteEvent) client->server: (Node) request one hit on a Wood/interactive node.
--   EquipTool   (RemoteEvent) client->server: (ToolName|nil) equip/unequip the proximity tool. The
--               server parents the real tool onto the character so all players see it.
--   ChopBlocked (RemoteEvent) server->client: (ToolName, RequiredLevel) this player's swing was
--               refused by the tool tier gate. FIRED AT ONE PLAYER, and it has to be - see the
--               tool gate below for what happens when a refusal goes out as a node attribute.
--   GemDrop     (RemoteEvent) server->client: (Origin: Vector3, Amount) this player's hit dropped gems
--               (already granted). Fired at ONE player - see RollGemDrop.
--
-- TOOLS
--   ReplicatedStorage.Assets.GAME.Tools.<ToolName> (Axe/Pickaxe). Auto-detects Tool vs Model:
--     Tool  -> parented to the character (auto-grips its Handle to the right hand).
--     Model -> welded to the right hand at RightHand.CFrame * RightGripAttachment.CFrame * Grip,
--              the same frame Roblox uses for a real Tool. Grip comes from
--              ResourceNodeCatalog.ToolGrips[ToolName]; tune the tool's pose there, not here.
--              Size comes from ResourceNodeCatalog.ToolScales[ToolName], applied about the Handle.
--
-- API:
--   ResourceNodeService.Start()
--   ResourceNodeService.ChopNode(Player, Node, FromPosition, Options?)
--       One hit on Node, credited to Player, resolved from an arbitrary position - the entry point
--       for agents that are not the player's own character (hired workers). Options.DebounceKey
--       scopes the per-chopper debounce; Options.Source labels the material grant; Options.Sink
--       redirects the yield away from the inventory (workers carry it to the hut instead);
--       Options.Agent is stamped on the node so clients can tell whose hit it was.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")

local GameInventoryFacade -- resolved in Start to avoid load-order coupling
local ChopBlockedRemote -- resolved in Start; the tool-tier refusal, with its toast
local ChopRefusedRemote -- resolved in Start (v3.9.264); every other refusal of a player's swing, silent
local GemDropRemote -- resolved in Start; tells one player their hit dropped gems
local Wallet = require(Shared:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("Wallet"))

-- An enchantment's Effect table while the player has it equipped, else nil. Resolved lazily so this
-- module never waits on the shop services, and wrapped so a problem there can never stop a tree falling.
local function GetEnchantEffect(Player, Id)
	local Ok, Effect = pcall(function()
		local Module = game:GetService("ServerScriptService").Server.GAME.Shop:FindFirstChild("EnchantmentService")
		return Module and require(Module).GetEffect(Player, Id)
	end)
	return Ok and Effect or nil
end

-- LUCKY LOOT: how much more often rare drops happen for this player. 1 when not equipped.
-- PET PERKS (v3.9.356): the following pets' bonus of one type (0 when none). Lazy and wrapped, so a missing
-- service can never stop a swing.
local function PetBonus(Player, PerkType)
	local Ok, Bonus = pcall(function()
		local Module = game:GetService("ServerScriptService").Server.GAME.Pets:FindFirstChild("PetPerkService")
		return Module and require(Module).GetBonus(Player, PerkType) or 0
	end)
	return Ok and tonumber(Bonus) or 0
end

local function DropLuck(Player)
	local Effect = GetEnchantEffect(Player, "LuckyLoot")
	return Effect and math.max(1, tonumber(Effect.DropChanceMultiplier) or 1) or 1
end
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))
local GoldFarmerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("GoldFarmerConfig"))
-- The fishing rod is a proximity tool like the axe, armed by standing on a dock instead of by a node.
local FishingConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("FishingConfig"))
local RainbowNodeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("RainbowNodeConfig"))
local PowerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PowerConfig"))
local MegaTreeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MegaTreeConfig"))
local BiomeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BiomeConfig"))
local MagicEventConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MagicEventConfig"))
local DoubleResourcesConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("DoubleResourcesConfig"))

-- Forward declaration. The award code sits ABOVE the pass helpers but asks about ownership, and a
-- plain local declared later is a different variable to the one it can see - the call would compile
-- and then silently never fire, which is how the galaxy chain went quiet.
local OwnsPass
local GalaxyToolsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("GalaxyToolsConfig"))

local function ResolveSharedGameFolder()
	for _ = 1, 50 do
		for _, Child in ipairs(Shared:GetChildren()) do
			if Child.Name == "GAME" and Child:FindFirstChild("Resources") then
				return Child
			end
		end
		task.wait(0.1)
	end

	return Shared:WaitForChild("GAME")
end

local SharedGameFolder = ResolveSharedGameFolder()
local ResourceNodeUtils = require(SharedGameFolder:WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))
local ToolAttachUtils = require(SharedGameFolder:WaitForChild("Resources"):WaitForChild("ToolAttachUtils"))
local MegaTreeUtils = require(SharedGameFolder:WaitForChild("World"):WaitForChild("MegaTreeUtils"))

-- Achievements go through a SHIM rather than the manager directly.
--
-- Requiring the manager at the top of a service puts it in that service's critical path, and
-- it runs code at module scope - so anything wrong in it takes this service down and the
-- bootstrap with it. The shim resolves lazily and swallows failures.
local Achievements = require(script:FindFirstAncestor("GAME"):WaitForChild("Progression"):WaitForChild("Achievements"))

local ResourceNodeService = {}

local Settings = ResourceNodeCatalog.Settings
local HIT_LOCK_UNTIL_ATTRIBUTE = "ResourceHitLockUntil"
local REGROW_TOKEN_ATTRIBUTE = "ResourceRegrowToken"

-- GROWING BACK IS PROTECTED (v3.8.64).
--
-- True from the moment a node takes its FIRST step back toward full until it gets there, and nil at
-- every other moment - including the thirty second delay before stepping starts, when the node is
-- still a stump and is a perfectly fair target.
--
-- A node wearing this is not choppable. Hitting a sapling used to knock it back to a stump AND restart
-- the whole delay, so a player swinging near a stand kept resetting it at the first tier and the other
-- two growth stages were never seen. Growth now always finishes.
--
-- ON THE NODE rather than in NodeRuntime, because the client reads it too: its swing skips a protected
-- node and finds another tree instead of firing a request the server can only throw away.
local REGROWING_ATTRIBUTE = "ResourceRegrowing"

local IsStarted = false
local NodeRuntime = {} -- Node -> { State, LastHit, RegrowToken, NodeName }
local TrackedNodes = {} -- Node -> true (every live resource node)
local PendingNodes = {} -- Node -> true while a tagged clone waits to enter workspace
local LastHitStamp = {} -- Node -> { [Player] = tick } debounce
local EquippedTool = {} -- Player -> ToolName currently equipped

-- Resolved lazily and cached. Requiring Processing at the top would make resource gathering depend
-- on that module loading first, and a missing Processing folder would take chopping down with it.
--
-- The folder is resolved from `script` the same way GetInventoryService does it. It used to read a
-- module-level `GameFolder` that does not exist here - only Shared and SharedGameFolder are declared
-- at the top - so the lookup indexed nil, the pcall swallowed it, and this returned nil on every
-- call. Nothing gathered from a node was ever recorded in MaterialsUnlocked as a result, which kept
-- the Stone row of the wallet bar hidden forever even while it counted correctly.
local MarkUnlockedFunction = nil
local function GetMarkUnlocked()
	if MarkUnlockedFunction then
		return MarkUnlockedFunction
	end

	local Ok, Module = pcall(function()
		local ServerRoot = script:FindFirstAncestor("Server") or game:GetService("ServerScriptService")
		local GameFolder = script:FindFirstAncestor("GAME") or ServerRoot:WaitForChild("GAME")
		return require(GameFolder:WaitForChild("Processing"):WaitForChild("ProcessingService"))
	end)

	if Ok and type(Module) == "table" and type(Module.MarkUnlocked) == "function" then
		MarkUnlockedFunction = Module.MarkUnlocked
	end

	return MarkUnlockedFunction
end

local function GetInventoryService()
	if not GameInventoryFacade then
		local ServerScriptService = game:GetService("ServerScriptService")
		local ServerRoot = script:FindFirstAncestor("Server") or ServerScriptService
		local GameFolder = script:FindFirstAncestor("GAME") or ServerRoot:WaitForChild("GAME")
		GameInventoryFacade = require(GameFolder:WaitForChild("Inventory"):WaitForChild("InventoryService"))
	end
	return GameInventoryFacade
end

-- ---------------------------------------------------------------------------------------------
-- Node state
-- ---------------------------------------------------------------------------------------------

local CachedRainbowService = nil

-- Lazily, like the others: RainbowNodeService sits in this same folder and requiring it at the top
-- would make the two modules require each other on load.
local function GetRainbowService()
	if CachedRainbowService == nil then
		local Module = script.Parent:FindFirstChild("RainbowNodeService")
		CachedRainbowService = Module and require(Module) or false
	end
	return CachedRainbowService or nil
end

local function InitNode(Node)
	if TrackedNodes[Node] then
		return
	end

	if not ResourceNodeUtils.IsLiveNodeInstance(Node) then
		if ResourceNodeUtils.CanBecomeLiveNode(Node) and not PendingNodes[Node] then
			PendingNodes[Node] = true
			task.spawn(function()
				local IsLive = ResourceNodeUtils.WaitForLiveNode(Node, 5)
				PendingNodes[Node] = nil
				if IsLive then
					InitNode(Node)
				end
			end)
		end
		return
	end

	local NodeName = ResourceNodeUtils.GetNodeNameFromInstance(Node)
	if not NodeName then
		return
	end
	local InitialState = math.clamp(tonumber(Node:GetAttribute("ResourceState")) or 0, 0, ResourceNodeUtils.GetMaxState())

	TrackedNodes[Node] = true
	NodeRuntime[Node] = {
		State = InitialState,
		LastHit = 0,
		RegrowToken = tonumber(Node:GetAttribute(REGROW_TOKEN_ATTRIBUTE)) or 0,
		NodeName = NodeName,
	}

	if Node:GetAttribute(HIT_LOCK_UNTIL_ATTRIBUTE) == nil then
		Node:SetAttribute(HIT_LOCK_UNTIL_ATTRIBUTE, 0)
	end
	if Node:GetAttribute(REGROW_TOKEN_ATTRIBUTE) == nil then
		Node:SetAttribute(REGROW_TOKEN_ATTRIBUTE, 0)
	end
	-- Cleared rather than defaulted: a node entering the world is not mid-regrow, and a stale true
	-- carried in on a re-tagged clone would make it permanently unchoppable.
	Node:SetAttribute(REGROWING_ATTRIBUTE, nil)
	Node:SetAttribute("ResourceState", InitialState)

	-- RAINBOW ROLL, on a node entering the world: the plot built on join, and every plot bought after.
	--
	-- Whole nodes only. Rolling a stump would hand out a rainbow the player cannot see until it grows
	-- back, and by then the regrow has rolled it again anyway.
	--
	-- Deferred so the node is fully parented and tagged first: Consider walks up to the plot to find the
	-- owner and to count that island's existing rainbows.
	if InitialState <= 0 then
		task.defer(function()
			local Rainbow = GetRainbowService()
			if Rainbow then
				Rainbow.Consider(Node)
			end
		end)
	end
end

local function ReleaseNode(Node)
	PendingNodes[Node] = nil
	TrackedNodes[Node] = nil
	NodeRuntime[Node] = nil
	LastHitStamp[Node] = nil
end

-- Whose plot a node stands on.
--
-- PlotService parents an Owner ObjectValue to each plot, so the walk looks for THAT rather than
-- matching a folder name against a player. The plot folders are not named after players - the
-- parts under workspace.GAME.Plots are numbered spawn markers - so a name match would have found
-- nothing and the blessing would have silently never applied.
--
-- Returns nil outside a plot, which is correct: a node nobody owns gets no boost.
-- PowerService is resolved LAZILY, not at the top of the file.
--
-- PowerService already requires THIS module, so requiring it back at load time is a cycle: each waits
-- for the other and neither finishes, taking the whole server bootstrap with it. That is exactly what
-- happened.
--
-- By the time a node regrows, both modules are long since loaded, so resolving here is safe.
local CachedPowerService = nil

local function GetPowerService()
	if CachedPowerService == nil then
		local Powers = script:FindFirstAncestor("GAME"):FindFirstChild("Powers")
		local Module = Powers and Powers:FindFirstChild("PowerService")
		CachedPowerService = Module and require(Module) or false
	end
	return CachedPowerService or nil
end

local function GetPlotOwner(Node)
	local Current = Node
	while Current and Current ~= workspace do
		local Owner = Current:FindFirstChild("Owner")
		if Owner and Owner:IsA("ObjectValue") and Owner.Value then
			return Owner.Value
		end
		Current = Current.Parent
	end

	return nil
end

-- May this player work this node?
--
-- Their own island always, plus any island whose owner has granted them permission.
--
-- THIS COMMENT USED TO SAY THE DROPS GO TO WHOEVER SWUNG. They do not, and have not for a long time -
-- see the Recipient note further down, which pays the island's OWNER. Corrected v3.9.24; three copies
-- of the old claim were still in the tree, including the two module headers a reader starts from.
--
-- Resolved lazily to keep the commerce and permission layers off this module's load path.
local function MayWorkNode(Player, Node)
	local PlotOwner = GetPlotOwner(Node)

	-- nil OWNER IS ALLOWED ON PURPOSE. A node outside any plot belongs to nobody, so there is nobody
	-- to steal from - and that is the line a shared Center island would arrive through.
	if PlotOwner == nil or PlotOwner == Player then
		return true
	end

	local Ok, Allowed = pcall(function()
		local Server = game:GetService("ServerScriptService"):FindFirstChild("Server")
		local Game = Server and Server:FindFirstChild("GAME")
		local World = Game and Game:FindFirstChild("World")
		local Module = World and World:FindFirstChild("IslandPermissionService")
		if not Module then
			return false
		end
		return require(Module).IsAllowed(PlotOwner, Player) == true
	end)

	return Ok and Allowed == true
end

-- UpgradesService, resolved LAZILY.
--
-- It requires InventoryService, which reaches back into this file's neighbours on the payout path.
-- Resolving it at load time risks the same cycle the PowerService lookup above documents.
local CachedUpgradesService = nil

local function GetUpgradesService()
	if CachedUpgradesService == nil then
		local GameFolder = script:FindFirstAncestor("GAME")
		local Progression = GameFolder and GameFolder:FindFirstChild("Progression")
		local Module = Progression and Progression:FindFirstChild("UpgradesService")
		CachedUpgradesService = Module and require(Module) or false
	end

	return CachedUpgradesService or nil
end

-- A node that has just finished growing back rolls again from scratch.
--
-- The rainbow is SPENT when the node is felled, so this is not "keep it" - it is a fresh 5% on a fresh
-- tree, which is what keeps them appearing through a session instead of only on the plot as joined.
local function RollRainbowOnRegrow(Node)
	-- MIDAS TOUCH: a node felled by a player with it equipped may have been marked to come back gold.
	-- Applied HERE, the moment it is whole again, and BEFORE the rainbow roll - which skips gilded nodes,
	-- so the two can never land on one tree.
	if Node:GetAttribute("MidasPending") == true then
		Node:SetAttribute("MidasPending", nil)
		if Node:GetAttribute("IsRainbow") ~= true then
			Node:SetAttribute("IsGold", true)
		end
	end

	task.defer(function()
		local Rainbow = GetRainbowService()
		if Rainbow then
			Rainbow.Consider(Node)
		end
	end)
end

local function StartRegrow(Node)
	local Runtime = NodeRuntime[Node]
	if not Runtime then
		return
	end

	local Token = (tonumber(Node:GetAttribute(REGROW_TOKEN_ATTRIBUTE)) or 0) + 1
	Node:SetAttribute(REGROW_TOKEN_ATTRIBUTE, Token)
	Runtime.RegrowToken = Token

	-- FRESHNESS STAMP for the caretaker sweep in Start. Refreshed here and on every step below, so a
	-- live regrow can never look abandoned and an abandoned one always does.
	--
	-- ON THE RUNTIME, NOT AN ATTRIBUTE: this is server bookkeeping and nothing outside this file needs
	-- it, so there is no reason to replicate a timestamp to every client on every step.
	Runtime.RegrowStamp = os.clock()

	-- EVERY CYCLE STARTS UNPROTECTED, and this is the one place that guarantees it. StartRegrow runs on
	-- every hit and on an area blast, so clearing here means the flag can never outlive the regrow that
	-- set it - an abandoned task cannot leave a node protected forever, whichever way it was abandoned.
	Node:SetAttribute(REGROWING_ATTRIBUTE, nil)

	task.spawn(function()
		-- A regrow boost (Fertilizer) shortens the wait rather than removing it.
		--
		-- It USED to skip both waits entirely. StartRegrow runs on EVERY chop, not just the felling
		-- one, so with no delay each hit was undone in the same frame it landed and the tree could
		-- never be broken at all. Skipping the loop's wait as well left a `while true` with no yield
		-- in it, stepping the whole tree back inside one frame.
		--
		-- Checked HERE rather than when the node was felled, so the boost expiring mid-regrow leaves
		-- the node growing back normally rather than frozen part-way.
		local Owner = GetPlotOwner(Node)
		local BoostEntry = nil
		if Owner then
			for PowerName, Entry in pairs(PowerConfig.Powers) do
				local Powers = GetPowerService()
				if Entry.InstantRegrow and Powers and Powers.IsActive(Owner, PowerName) then
					BoostEntry = Entry
					break
				end
			end
		end

		local DelaySeconds = Settings.RegrowDelaySeconds
		local StepSeconds = Settings.RegrowStepSeconds

		-- THE ISLAND'S SIZE LENGTHENS THE WAIT. See RegrowDelayTiers in ResourceNodeCatalog.
		--
		-- Taken from the NODE'S OWNER rather than whoever swung, so a visitor chopping on a friend's
		-- expanded island gets that island's pacing - the node belongs to the plot, not to the chopper.
		--
		-- Applied BEFORE the boost and the upgrade below, so both still work against it: a Fertilizer
		-- replaces the number outright and Regrowth Speed divides it, which is what finally gives that
		-- upgrade something worth buying late.
		local Tiers = Settings.RegrowDelayTiers
		if type(Tiers) == "table" and Owner then
			local Plots = 0
			pcall(function()
				local Service = game:GetService("ServerScriptService"):FindFirstChild("Server")
				local Game = Service and Service:FindFirstChild("GAME")
				local World = Game and Game:FindFirstChild("World")
				local Module = World and World:FindFirstChild("PlotService")
				if Module then
					Plots = tonumber(require(Module).GetPlotCount(Owner)) or 0
				end
			end)

			-- Highest matching band wins, so the table can be written in any order.
			for _, Tier in ipairs(Tiers) do
				local Needed = tonumber(Tier.Plots) or 0
				local Value = tonumber(Tier.DelaySeconds)
				if Value and Plots >= Needed and Value > DelaySeconds then
					DelaySeconds = Value
				end
			end
		end

		if BoostEntry then
			-- Defaulted rather than required, so a boost that only sets InstantRegrow still behaves.
			DelaySeconds = tonumber(BoostEntry.RegrowDelaySeconds) or 1.5
			StepSeconds = tonumber(BoostEntry.RegrowStepSeconds) or 0
		end

		-- The permanent Regrowth Speed upgrade, applied on top of whatever the boost decided.
		--
		-- DIVIDES the waits rather than replacing them, so it stacks with a Fertilizer instead of one
		-- cancelling the other, and a player who has bought neither is unaffected at 1x.
		local Owner2 = Owner or GetPlotOwner(Node)
		if Owner2 then
			local Upgrades = GetUpgradesService()
			if Upgrades then
				local Multiplier = tonumber(Upgrades.GetValue(Owner2, "RegrowthSpeed")) or 1
				if Multiplier > 1 then
					DelaySeconds = DelaySeconds / Multiplier
					StepSeconds = StepSeconds / Multiplier
				end
			end
		end

		-- Always a real wait. This is what lets the tree actually fall and stay down long enough to
		-- read as broken before it springs back, and what stops a fresh hit being cancelled out.
		if DelaySeconds > 0 then
			task.wait(DelaySeconds)
		end

		-- A newer hit during the wait bumps the token and this task is abandoned.
		local Current = NodeRuntime[Node]
		if not Current or tonumber(Node:GetAttribute(REGROW_TOKEN_ATTRIBUTE)) ~= Token then
			return
		end

		-- Straight back to full in one motion, which is what a zero step means. Done as a single
		-- assignment rather than a loop with no wait in it.
		if StepSeconds <= 0 then
			Current.State = 0
			if Node.Parent then
				Node:SetAttribute("ResourceState", 0)
				RollRainbowOnRegrow(Node)
			end
			return
		end

		-- Step the state back down to full, one state per StepSeconds. The token is stored on the node
		-- Instance so newer hits cancel older regrow tasks even across duplicate script state.
		while true do
			Current = NodeRuntime[Node]
			if not Current or tonumber(Node:GetAttribute(REGROW_TOKEN_ATTRIBUTE)) ~= Token then
				return
			end
			local State = math.clamp(tonumber(Node:GetAttribute("ResourceState")) or Current.State or 0, 0, ResourceNodeUtils.GetMaxState())
			if State <= 0 then
				return
			end

			task.wait(StepSeconds)

			Current = NodeRuntime[Node]
			if not Current or tonumber(Node:GetAttribute(REGROW_TOKEN_ATTRIBUTE)) ~= Token then
				return
			end

			State = math.clamp(tonumber(Node:GetAttribute("ResourceState")) or Current.State or 0, 0, ResourceNodeUtils.GetMaxState())
			Current.State = math.max(State - 1, 0)
			if Node.Parent then
				-- Raised WITH the first step and dropped ON the last, in the same breath as the state
				-- write so there is no frame where the node is visibly growing and still choppable.
				-- Idempotent, so it costs one attribute write per step and needs no separate latch.
				Node:SetAttribute(REGROWING_ATTRIBUTE, Current.State > 0 or nil)
				Node:SetAttribute("ResourceState", Current.State)

				-- Still alive, still working. See the stamp's note in StartRegrow.
				Current.RegrowStamp = os.clock()

				-- FULLY GROWN AGAIN: roll it. This is the moment that keeps rainbows appearing across a
				-- session rather than only on the plot the player joined with.
				if Current.State <= 0 then
					RollRainbowOnRegrow(Node)
				end
			end
		end
	end)
end

-- One hit on a node, credited to Player, resolved from FromPosition rather than from the player's
-- character - so a hired worker's swing takes exactly this path (material roll, lucky double, fruit
-- on the felling hit, LastChop* stamps, state advance, regrow) instead of a parallel copy of it.
local function ResolveChop(Player, Node, FromPosition, Options)
	if typeof(Node) ~= "Instance" or not TrackedNodes[Node] then
		return
	end

	if typeof(FromPosition) ~= "Vector3" then
		return
	end

	local Runtime = NodeRuntime[Node]
	if not Runtime then
		return
	end

	local NodeName = Runtime.NodeName
	if not ResourceNodeUtils.IsInteractive(NodeName) then
		return -- Stone mining interaction is TBD; only interactive (Wood) nodes are choppable now
	end

	-- YOUR OWN ISLAND ONLY, and this is the gate that decides it - nothing above it ever asked whose
	-- land the node was standing on.
	--
	-- Every client discovers nodes with CollectionService, which returns every tagged node in the
	-- world, so a visitor could walk onto somebody else's plot and chop and mine it: they kept the
	-- yield, and the owner came back to felled trees and emptied rock regrowing on the owner's clock.
	--
	-- Owner comes from the plot's own ObjectValue rather than from a name match, because the folder is
	-- named after the player but the parts under it are not - the same reason GetPlotOwner exists for
	-- the regrow blessing.
	--
	-- nil OWNER IS ALLOWED ON PURPOSE. A node outside any plot belongs to nobody, so there is nobody to
	-- steal from - and that is the line a shared Center island would arrive through, exactly as the
	-- client's IsLocalPlayerNode note describes.
	--
	-- Hired workers pass straight through: WorkerService credits the chop to the plot's owner, so
	-- Player IS the owner on that path.
	--
	-- Silent. The client refuses the swing first and says why; this is the authority behind it, and a
	-- refusal that reaches here is a stale session or a modified client.
	-- PERMISSION, not just ownership. Your own island always, plus any island whose owner has granted
	-- you access this session - see IslandPermissionService.
	--
	-- Silent. The client refuses the swing first and says why; this is the authority behind it, so a
	-- refusal that reaches here is a stale session or a modified client.
	if not MayWorkNode(Player, Node) then
		return
	end

	local MaxState = ResourceNodeUtils.GetMaxState()
	local CurrentState = math.clamp(tonumber(Node:GetAttribute("ResourceState")) or Runtime.State or 0, 0, MaxState)
	Runtime.State = CurrentState
	if CurrentState >= MaxState then
		return -- depleted; must regrow first
	end

	-- LEAVE IT ALONE UNTIL IT IS WHOLE.
	--
	-- A node that has started growing back finishes first. Without this a swing knocked the sapling
	-- straight back to a stump and restarted the full delay, so a stand being farmed never got past its
	-- first growth tier - the player saw it start to grow, saw it flattened, and never saw the other two
	-- stages at all.
	--
	-- SILENT, like the ownership gate above it: the client already skips a protected node when it picks
	-- what to swing at, so the swing lands on another tree rather than on nothing. A request that
	-- reaches here raced the attribute, and there is nothing useful to say about that.
	--
	-- The window is short - MaxState steps of RegrowStepSeconds, three seconds today - and it is not the
	-- thirty second delay: a stump is still a fair target for the whole of that.
	--
	-- BYPASSED FOR AN INSTANT FELL. StartRegrow runs after EVERY state advance, so the node is marked
	-- regrowing the moment the first hit lands - and the follow-up hits of the same swing were then
	-- turned away here. That is why a galaxy swing paid one hit's worth instead of the whole tree.
	--
	-- Only server code that is finishing a node it has already started sets this. It is not a way to
	-- beat the regrow, because the node is felled in the same call.
	local IgnoreRegrowing = type(Options) == "table" and Options.IgnoreRegrowing == true
	if not IgnoreRegrowing and Node:GetAttribute(REGROWING_ATTRIBUTE) == true then
		return
	end

	-- Distance check (authoritative): chopper to node pivot, within chop range + tolerance.
	--
	-- Skipped when the caller says so: a placeable like the drill hits from 50 studs away, which is
	-- well beyond any chop range. The caller is server code that has already done its own reach check,
	-- so the gate here would be a second, tighter check that silently rejects everything.
	-- Computed here rather than inside the skip block: the chop DIRECTION uses NodePosition later
	-- to decide which way the tree falls, and it runs regardless of whether the distance was checked.
	-- My previous edit put NodePosition inside the if-block, so when SkipDistanceCheck was true it
	-- was never assigned and line 566 threw "attempt to index nil with 'X'".
	local NodePosition = ResourceNodeUtils.GetNodePivot(Node).Position

	local SkipDistance = type(Options) == "table" and Options.SkipDistanceCheck
	if not SkipDistance then
		local Range = ResourceNodeUtils.GetChopRange(NodeName) + Settings.DistanceTolerance
		if (FromPosition - NodePosition).Magnitude > Range then
			return
		end
	end

	-- Per-chopper debounce, keyed by DebounceKey: the Player for a real swing, the worker model for a
	-- hired one, so a player and their own worker on the same tree do not eat each other's cooldown.
	-- The per-NODE lock below is shared by everyone regardless, so two choppers still serialize.
	local DebounceKey = (type(Options) == "table" and Options.DebounceKey) or Player
	LastHitStamp[Node] = LastHitStamp[Node] or {}
	local Now = os.clock()
	local Last = LastHitStamp[Node][DebounceKey]
	-- A player's own swing is rate-limited by TakePlayerHit's allowance instead (v3.9.259), which is
	-- what stops a jittered packet being dropped here. Workers and server callers keep the hard gap.
	local SkipChopperDebounce = type(Options) == "table" and Options.SkipChopperDebounce == true
	if not SkipChopperDebounce and Last and (Now - Last) < Settings.HitDebounceSeconds then
		return
	end

	-- Per-node debounce. This is intentionally stored on the node Instance, not just in this
	-- module's runtime table, so one tree cannot be advanced twice inside the visual settle window
	-- even if two players swing together or Studio has duplicate server script state.
	local HitLockUntil = tonumber(Node:GetAttribute(HIT_LOCK_UNTIL_ATTRIBUTE)) or 0
	if Now < HitLockUntil then
		return
	end

	Node:SetAttribute(HIT_LOCK_UNTIL_ATTRIBUTE, Now + Settings.HitDebounceSeconds)
	LastHitStamp[Node][DebounceKey] = Now

	-- Where the yield GOES. By default it lands in the chopper's inventory; a Sink takes it instead,
	-- which is how a hired worker carries its haul to the hut rather than paying the player per swing.
	-- Everything else about the hit - the roll, the bonus, the fruit, the state advance - is identical
	-- either way, because the payout destination is the only thing that differs.
	local Sink = (type(Options) == "table" and type(Options.Sink) == "function") and Options.Sink or nil
	local GrantSource = (type(Options) == "table" and Options.Source) or "ResourceNode"

	-- HELPING PAYS THE ISLAND'S OWNER, NOT THE HELPER.
	--
	-- A visitor with permission is doing the owner's work for them - that is the whole point of granting
	-- access. The drops therefore go to whoever owns the plot, and the helper gets nothing material out
	-- of it. Nobody's island is a farm somebody else can strip.
	--
	-- Nil owner means a node outside any plot, which nobody owns, so it pays the chopper as before.
	local Recipient = GetPlotOwner(Node) or Player

	local function Award(ItemName, Amount, Reason)
		if Sink then
			Sink(ItemName, Amount, Reason)
		else
			GetInventoryService().GrantItem(Recipient, ItemName, Amount, { Source = Reason })
		end

		-- Record the first time a material is GATHERED, not only processed. Until now only the sawmill
		-- and the worker hut ever marked anything, so a material that can only be mined or chopped
		-- never registered and never announced. Hooked here because Award is the single point every
		-- yield passes through. ProcessingConfig.UnlockBannerExclude still decides which ones actually
		-- show a banner, so Logs and fruit stay silent while Stone gets one.
		--
		-- Marked for the RECIPIENT, not the chopper: an unlock banner for something that went into
		-- somebody else's bag would be announcing a material the player has not actually got.
		local Marker = GetMarkUnlocked()
		if Marker then
			pcall(Marker, Recipient, ItemName)
		end
	end

	-- Grant materials (best-effort; a failed grant still lets the node fall). The per-hit amount is
	-- rolled HERE, server-side, and stamped on the node as LastChopAmount so clients render exactly
	-- what was granted instead of guessing. Set before ResourceState, which is what clients watch.
	local Entry = ResourceNodeUtils.GetEntry(NodeName)

	-- Tool tier gate. Checked on the SERVER so a client cannot chop a node it has not earned, and
	-- checked before anything is spent or granted. The requirement lives on the node, so a new gated
	-- material is one config line.
	--
	-- The DECISION lives in ResourceNodeUtils.CanPlayerBreak, so the client's rocket targeting asks
	-- exactly the question this does rather than carrying a second copy of the rule that can drift. It
	-- reads the Player attribute published by ToolUpgradeService; this used to require that service
	-- behind a pcall and fall back to level 1 on ANY failure - silently, so a correct level 2 profile
	-- still read as 1 and bamboo stayed blocked forever.
	if Entry and Entry.RequiredToolLevel and not ResourceNodeUtils.CanPlayerBreak(Player, NodeName) then
		-- Told to the ONE player whose swing was refused, so they know WHY rather than the swing
		-- silently doing nothing.
		--
		-- THIS USED TO BE THREE NODE ATTRIBUTES AND THAT WAS A BROADCAST. A node is a replicated
		-- Workspace instance, so every attribute written to it reaches EVERY client, and every client
		-- runs a GetAttributeChangedSignal watcher on every node. One player swinging a level 1 axe at
		-- bamboo therefore put "Axe Level 2 Required" on the screen of everyone in the server -
		-- including players nowhere near it, and including players who DO have the axe.
		--
		-- A refusal is addressed to one person. Attributes have no addressee, so they were the wrong
		-- carrier no matter how the client filtered them: even a correct filter still ships one
		-- player's failures to everyone else's client.
		--
		-- No throttle here. The client owns that, because it is the client's screen that fills up, and
		-- Notify already throttles by message text.
		if ChopBlockedRemote and typeof(Player) == "Instance" and Player:IsA("Player") then
			ChopBlockedRemote:FireClient(Player, Entry.RequiredTool or "Axe", Entry.RequiredToolLevel)
		end
		return
	end

	-- HOW FAR THIS HIT TAKES THE NODE, worked out BEFORE the yield rather than after it.
	--
	-- Frenzy fells anything in ONE hit, so a frenzied swing has to pay for every state it SKIPS. This
	-- used to roll a single hit's material and only then jump the state to max, so felling a three
	-- state tree outright paid a third of what chopping it down by hand does - the boost made the tree
	-- fall faster and the player poorer, which is the opposite of a boost.
	--
	-- Read HERE, after the tool gate above, so it can never open a node the player has not earned: a
	-- level 1 axe still cannot touch bamboo mid-frenzy.
	-- Options.Fell (v3.9.406): the caller felled it outright - a rocket that landed. Same path as Frenzy,
	-- so it pays for every state it skips; the tool gate above still applies.
	local Frenzied = (type(Options) == "table" and Options.Fell == true)
		or (Player:GetAttribute("FrenzyUntil") ~= nil
			and os.clock() < (tonumber(Player:GetAttribute("FrenzyUntil")) or 0))

	local NextState = Frenzied and MaxState or math.min(CurrentState + 1, MaxState)
	local StatesTaken = math.max(1, NextState - CurrentState)

	-- Whether THIS hit is the one that fells it. Everything that only drops on the felling blow - the
	-- fruit, a node's own bonus drop - keys off this rather than CurrentState + 1, which is only the
	-- same thing while the node is stepping one state at a time. A frenzied fell skipped both.
	local Fells = NextState >= MaxState

	local Amount = 0

	if Entry and Entry.Material then
		local Min, Max = ResourceNodeUtils.GetMaterialRange(NodeName)
		if Max > 0 then
			-- Rolled once PER STATE rather than multiplied, so a frenzied fell has the same spread as
			-- chopping the tree down by hand: the average matches and so does the variance.
			for _ = 1, StatesTaken do
				Amount += (Min == Max) and Min or math.random(Min, Max)
			end
		end
	end

	-- RESOURCE BOOST POTION: a flat bonus on top of whatever the hit already paid.
	--
	-- Applied BEFORE the lucky roll and the gold multiplier, so a boosted hit on a gilded tree doubles
	-- the bonus too. That is the same reasoning gold and lucky already stack by: they are separate
	-- ideas and all of them landing at once should feel like all of them landing at once.
	--
	-- Only when the hit paid something. A node that yields nothing this swing should not start paying
	-- because a potion is running.
	if Amount > 0 then
		local Until = tonumber(Player:GetAttribute("BonusResourceUntil"))
		if Until and os.clock() < Until then
			local Every = math.max(1, math.floor(tonumber(Player:GetAttribute("BonusResourceEvery")) or 1))

			-- COUNTED, not rolled. "Every other hit" has to be exactly that: a 50% roll can miss five in
			-- a row, and a boost somebody paid for should be predictable.
			--
			-- The count lives on the PLAYER rather than the node, or moving to a fresh tree would reset
			-- the rhythm and every first hit would be the unlucky one.
			local Count = (tonumber(Player:GetAttribute("BonusResourceCount")) or 0) + 1
			Player:SetAttribute("BonusResourceCount", Count)

			if Count % Every == 0 then
				Amount += math.max(0, math.floor(tonumber(Player:GetAttribute("BonusResourceAmount")) or 0))
			end
		end
	end

	-- A following SHEEP (ExtraDrop perk, v3.9.356): a chance of +1 material on the player's own hits - not
	-- their workers' (those carry an Agent). Added before the multipliers below, like the potion bonus.
	if Amount > 0 and not (type(Options) == "table" and Options.Agent) then
		local Chance = PetBonus(Player, "ExtraDrop")
		if Chance > 0 and math.random() < Chance then
			Amount += 1
		end
	end

	-- Lucky double. Rolled HERE, never on the client, and stamped alongside the amount so clients can
	-- render the bonus label without being trusted to decide whether it happened.
	local BonusConfig = ResourceNodeCatalog.MaterialBonus
	local BonusMultiplier = 1

	if Amount > 0 and BonusConfig and BonusConfig.Enabled ~= false then
		local OneIn = math.floor(tonumber(BonusConfig.BonusOneIn) or 0)
		local Multiplier = tonumber(BonusConfig.Multiplier) or 1
		if OneIn > 1 and Multiplier > 1 and math.random(1, OneIn) == 1 then
			BonusMultiplier = Multiplier
			Amount = math.floor(Amount * Multiplier)
		end
	end

	-- A gilded tree pays double, stacking with the bonus roll rather than replacing it: the two are
	-- separate ideas and a lucky chop on a gold tree should feel like both.
	--
	-- Applied BEFORE the award. It used to sit after, so the doubled figure was written to a local
	-- that was immediately discarded - the player got the normal amount and the popup showed it too.
	local IsGold = Node:GetAttribute("IsGold") == true
	if IsGold and Amount > 0 then
		local GoldMultiplier = math.max(1, tonumber(GoldFarmerConfig.MaterialMultiplier) or 2)
		Amount = math.floor(Amount * GoldMultiplier)
	end

	-- A RAINBOW NODE PAYS FIVE TIMES, the RainbowResources gamepass perk.
	--
	-- Applied like the gold multiplier and in the same place, but the two can never both fire: the roll
	-- skips gilded nodes and the Gold Farmer skips rainbow ones, because gold is worth 2x and rainbow 5x
	-- and converting either into the other silently changes what the player is looking at.
	--
	-- No pass check here. A node only becomes rainbow on an owner's island in the first place, so one
	-- existing at all IS the entitlement - and re-checking would mean a pass that lapsed mid-session
	-- turned a tree the player can see rainbow into an ordinary payout with no explanation.
	local IsRainbow = Node:GetAttribute("IsRainbow") == true
	if IsRainbow and Amount > 0 then
		local RainbowMultiplier = math.max(1, tonumber(RainbowNodeConfig.MaterialMultiplier) or 5)
		Amount = math.floor(Amount * RainbowMultiplier)
	end

	-- 2X RESOURCES, the gamepass.
	--
	-- Applied LAST, on top of the lucky roll and the gold tree, so it multiplies the final figure rather
	-- than the base. That is what "double the resources you get" means: whatever you were about to
	-- receive, twice.
	--
	-- Stacking is deliberate. They are three separate ideas - a pass you bought, a roll you got lucky
	-- on, and a tree the farmer gilded - and a lucky chop on a gold tree while owning the pass should
	-- feel like all three at once.
	--
	-- Applied BEFORE the award, for the reason written on the gold multiplier above: it used to sit
	-- after, and the doubled figure went into a local that was thrown away.
	local DoubledByPass = false
	if Amount > 0 and DoubleResourcesConfig.Enabled ~= false
		and OwnsPass(Player, DoubleResourcesConfig.PassName) then

		local PassMultiplier = math.max(1, tonumber(DoubleResourcesConfig.Multiplier) or 2)
		if PassMultiplier > 1 then
			Amount = math.floor(Amount * PassMultiplier)
			DoubledByPass = true
		end
	end

	if Amount > 0 then
		Award(Entry.Material, Amount, GrantSource)
	end


	-- STAMPED AS THE WHOLE SWING, not as this one hit.
	--
	-- A galaxy fell drives ResolveChop once per state INSIDE A SINGLE FRAME, and attribute replication
	-- only ever delivers the last value written in that frame. Each call overwrote the one before it, so
	-- the client popped "+1" over a rock it had just been paid three for - and the tool read as broken
	-- even though the inventory was always right. The payout was never the bug; the number was.
	--
	-- Only a caller that finishes a node within one swing sets AccumulateStamp, so what the client
	-- renders is the sum of every state that swing took. Whether the running total starts from zero is
	-- that caller's business: RunGalaxyChain clears a chained node first because nothing has stamped it
	-- yet, and deliberately does NOT clear the struck one, whose first state the player's own swing
	-- already stamped. An ordinary hit sets nothing here and still stamps exactly what it paid.
	local AccumulateStamp = type(Options) == "table" and Options.AccumulateStamp == true
	local StampedAmount = Amount
	if AccumulateStamp then
		StampedAmount += tonumber(Node:GetAttribute("LastChopAmount")) or 0
	end

	Node:SetAttribute("LastChopAmount", StampedAmount)
	-- Stamped so the client can mark a gold payout differently from a lucky one if it ever wants to.
	Node:SetAttribute("LastChopGold", IsGold)
	-- And a pass payout differently again, should the popup ever want to say why.
	Node:SetAttribute("LastChopPassDoubled", DoubledByPass)

	-- HIGHEST WINS across an accumulated swing, for the reason written on the amount above: a lucky roll
	-- on the first of three states would otherwise be erased by the two ordinary ones behind it, and the
	-- player would be paid the bonus without ever being told they got it.
	local StampedBonus = BonusMultiplier
	if AccumulateStamp then
		StampedBonus = math.max(StampedBonus, tonumber(Node:GetAttribute("LastChopBonus")) or 1)
	end

	Node:SetAttribute("LastChopBonus", StampedBonus)

	-- Whose hit this was. Clients read it to decide whether the payout feedback belongs to the LOCAL
	-- player: a worker's yield goes to the hut, so popping icons into the player would be a lie.
	Node:SetAttribute("LastChopAgent", (type(Options) == "table" and Options.Agent) or "")

	-- Rare fruit, rolled only on the hit that FELLS the tree. Granted here and stamped for the client,
	-- so the pickup animation is pure feedback for something the player already owns - it cannot be
	-- missed by walking away, and there is no collect remote to exploit.
	local FruitName = nil
	local FruitConfig = ResourceNodeCatalog.FruitDrop

	-- A node's own bonus drop: a rarer secondary yield rolled when it is fully mined. Separate from
	-- the fruit table because it is per NODE rather than a shared weighted pool, and because it has no
	-- model - the client just flies the icon, so a new bonus material needs only a catalog image.
	local Bonus = Entry and Entry.BonusDrop
	if Bonus and Bonus.Item then
		-- PER HIT (v3.9.267, Acorns): a bonus with PerHit rolls on EVERY landed hit, not only the one that
		-- fells the node. Everything else (Coal) still rolls once, on the fell.
		local Rolls = Fells or Bonus.PerHit == true
		if Rolls and math.random() < math.min(1, (tonumber(Bonus.Chance) or 0) * DropLuck(Player)) then
			-- Amount, or a random Amount..AmountMax when AmountMax is given (Acorns: 1-3).
			local Low = math.max(1, math.floor(tonumber(Bonus.Amount) or 1))
			local High = math.max(Low, math.floor(tonumber(Bonus.AmountMax) or Low))
			local BonusAmount = math.random(Low, High)
			Award(Bonus.Item, BonusAmount, "ResourceNodeBonusDrop")
			Node:SetAttribute("LastChopBonusDrop", Bonus.Item)
			Node:SetAttribute("LastChopBonusDropAmount", BonusAmount)
		else
			-- Cleared on EVERY hit that did not drop one, not only on a missed fell: the client reads this
			-- stamp on each hit's payout, so a stale value from an earlier drop would replay its icons.
			Node:SetAttribute("LastChopBonusDrop", "")
		end
	end

	-- Fruit falls out of TREES, not rocks. Checked before the roll so a stone node never enters the
	-- weighted pick at all. Keyed by category, so a new wood type is covered and a new stone type is
	-- excluded without touching this again.
	local FruitCategories = FruitConfig and FruitConfig.Categories
	local CategoryAllowed = (FruitCategories == nil)
		or (Entry and Entry.Category and FruitCategories[Entry.Category] == true)

	if FruitConfig and FruitConfig.Enabled ~= false and CategoryAllowed and Fells then
		local Chance = tonumber(FruitConfig.Chance) or 0

		-- The Fruit Chance upgrade, applied to the roll rather than to the weights: it makes fruit drop
		-- MORE OFTEN, not change which fruit you get.
		--
		-- Clamped to 1 so a high base chance cannot be pushed past certainty, which would silently waste
		-- every level above the one that reached it.
		-- READ FROM THE RECIPIENT, NOT THE SWINGER (v3.9.24). The fruit is granted to the island's owner
		-- two dozen lines below, so reading the upgrade off whoever happened to swing had it backwards
		-- both ways round: a helper's Fruit Chance levels boosted fruit that landed in somebody else's
		-- bag, and the owner's own levels did nothing at all while a friend was helping them.
		--
		-- RegrowthSpeed above already reads the owner. This is the same rule, applied to the same table.
		local Upgrades = GetUpgradesService()
		if Upgrades then
			local Multiplier = tonumber(Upgrades.GetValue(Recipient, "FruitChance")) or 1
			if Multiplier > 1 then
				Chance = math.min(1, Chance * Multiplier)
			end
		end

		-- LUCKY LOOT, from the player who swung (it is their enchantment), on top of the upgrade.
		Chance = math.min(1, Chance * DropLuck(Player))

		if Chance > 0 and math.random() < Chance then
			-- Weighted pick. Weights are relative, so they do not need to sum to anything in
			-- particular and a new fruit can be added without rebalancing the others.
			local Total = 0
			for _, Weight in pairs(FruitConfig.Weights or {}) do
				Total += math.max(0, tonumber(Weight) or 0)
			end

			if Total > 0 then
				local Roll = math.random() * Total
				-- Sorted so the pick is deterministic for a given roll; pairs() order is not stable.
				local Names = {}
				for Name in pairs(FruitConfig.Weights) do
					table.insert(Names, Name)
				end
				table.sort(Names)

				for _, Name in ipairs(Names) do
					Roll -= math.max(0, tonumber(FruitConfig.Weights[Name]) or 0)
					if Roll <= 0 then
						FruitName = Name
						break
					end
				end
			end
		end
	end

	if FruitName then
		Award(FruitName, 1, "ResourceNodeFruit")

		-- Counted where the fruit is actually GRANTED, so a roll that missed cannot award it - and
		-- counted for the player who GOT it (v3.9.24). It went to the swinger, so helping on a friend's
		-- island advanced the helper's "Fruit Collected" for fruit that landed in the friend's bag, while
		-- the friend who actually received it got no credit.
		--
		-- Exactly the rule Award already applies one line away, where MarkUnlocked is called for the
		-- Recipient so nobody is told they discovered a material they never received.
		--
		-- TreesFelled and RocksMined below deliberately stay with the SWINGER: those count an action the
		-- player performed, not a thing they were given.
		Achievements.Advance(Recipient, "FruitCollected", 1)
	end

	Node:SetAttribute("LastChopFruit", FruitName or "")

	-- Advance state + record the chop direction so clients tilt the model away from the chopper.
	--
	-- Decided further up, alongside the yield, because the two have to agree: the number of states this
	-- hit takes is exactly the number of rolls it was paid for.
	Runtime.State = NextState

	-- Gold survives every chop and is spent only when the tree is finally a stump.
	--
	-- Clearing it earlier meant a tree stopped LOOKING gold while still paying double, which reads as
	-- a bug from the player's side. The stump is the natural end: the gold went into the wood.
	if Runtime.State >= MaxState then
		Node:SetAttribute("IsGold", nil)

		-- Rainbow is spent the same way and for the same reason: it survives every swing and goes when
		-- the tree does. The regrow rolls a fresh 5% once it is whole again.
		Node:SetAttribute("IsRainbow", nil)
	end

	-- Achievements, counted on the FELLING blow only.
	--
	-- Keyed off Fells rather than each hit, so a tree that takes four swings counts once. IsGold is
	-- read from the local captured BEFORE the attribute is cleared above - reading the attribute here
	-- would always find nil on the very hit that matters.
	if Fells then
		local Interaction = Entry and Entry.Interaction

		if Interaction == "Chop" then
			Achievements.Advance(Player, "TreesFelled", 1)
			if IsGold then
				Achievements.Advance(Player, "GoldTreesFelled", 1)
			end
		elseif Interaction == "Mine" then
			Achievements.Advance(Player, "RocksMined", 1)
		end

		-- THE FRIENDSHIP METER, on the felling blow only and only when this is somebody else's island.
		--
		-- Recipient is the plot's owner - see the note where it is worked out. When it differs from the
		-- swinger, the swinger is helping, and that is exactly what the meter counts. A galaxy chain
		-- that takes three trees calls this three times, which is right: the meter measures what the
		-- owner actually got.
		--
		-- Resolved lazily and wrapped, so a missing service can never stop a tree falling.
		if Recipient ~= Player then
			pcall(function()
				local Server = game:GetService("ServerScriptService"):FindFirstChild("Server")
				local Game = Server and Server:FindFirstChild("GAME")
				local World = Game and Game:FindFirstChild("World")
				local Module = World and World:FindFirstChild("FriendshipService")
				if Module then
					require(Module).NoteHelp(Player, Recipient)
				end
			end)
		end
	end

	Runtime.LastHit = Now

	local FlatDelta = Vector3.new(NodePosition.X - FromPosition.X, 0, NodePosition.Z - FromPosition.Z)
	local ChopDir = FlatDelta.Magnitude > 0.001 and FlatDelta.Unit or Vector3.new(0, 0, 1)

	Node:SetAttribute("LastChopDir", ChopDir)
	Node:SetAttribute("ResourceState", Runtime.State)

	StartRegrow(Node)
end

-- Remote entry point: a real player swinging their own axe. The position comes from their character
-- and the debounce is keyed to the player themselves.
-- Forward declaration. TryChop and ChopNode both sit ABOVE the galaxy helpers but call into them, and
-- a plain local declared later is simply a different variable to the one they can see - the call would
-- compile and then never fire, which is exactly how the chain went silent.
local RunGalaxyChain

-- Enchantments that trigger when the player's own swing FELLS a node (v3.9.224). Each rolls on its own.
local function OnPlayerFelled(Player, Node)
	-- MIDAS TOUCH: marked now, turned gold when it grows back (RollRainbowOnRegrow).
	local Midas = GetEnchantEffect(Player, "MidasTouch")
	if Midas and math.random() < (tonumber(Midas.Chance) or 0) then
		Node:SetAttribute("MidasPending", true)
	end

	-- BOOMING BOMBS: an explosion that fells the nearest few nodes, paid like a bomb blast.
	local Bombs = GetEnchantEffect(Player, "BoomingBombs")
	if Bombs and math.random() < (tonumber(Bombs.Chance) or 0) then
		local Position = ResourceNodeUtils.GetNodePivot(Node).Position
		ResourceNodeService.FellNodesInRadius(Player, Position,
			tonumber(Bombs.RadiusStuds) or 25, 1, nil, math.max(1, math.floor(tonumber(Bombs.Count) or 5)))
		local Module = game:GetService("ServerScriptService").Server.GAME.Shop:FindFirstChild("EnchantmentService")
		if Module then
			require(Module).FireEffect(Player, "Explosion", Position)
		end
	end

	-- EARTHQUAKES: the Earthquake power, only if one is not already running (they never stack).
	local Quake = GetEnchantEffect(Player, "Earthquakes")
	if Quake and math.random() < (tonumber(Quake.Chance) or 0) then
		local Module = game:GetService("ServerScriptService").Server.GAME.Powers:FindFirstChild("PowerService")
		local Powers = Module and require(Module)
		if Powers and not Powers.IsActive(Player, "Earthquake") then
			Powers.Grant(Player, "Earthquake")
		end
	end
end

-- GEMS (v3.9.222): a OneIn chance, per landed hit of the player's OWN swing, to drop Min..Max gems.
--
-- Hooked here in TryChop rather than inside ResolveChop so only real swings roll: workers, the drill,
-- powers and the galaxy chain's extra nodes all go through ResolveChop too and must not.
--
-- Granted to the SWINGER, not the island owner. Materials follow the owner because a helper is doing
-- the owner's work, but the gems visibly fly into the player who swung, so that is who gets them.
--
-- Granted in the same call as the client is told (see below), so the pickup is feedback for gems
-- already in the wallet - it cannot be missed by walking away and there is no collect remote to exploit.
-- Sent to one player, not stamped on the node, so nobody else sees or hears someone else's drop.
local function RollGemDrop(Player, Node, OneInOverride)
	local Config = ResourceNodeCatalog.GemDrop
	if not Config or Config.Enabled == false then
		return
	end

	-- THE CHANCE (v3.9.380): Config.Chance (a share, 0.15 = 15%) when set, otherwise 1 / Config.OneIn.
	-- OneInOverride (v3.9.314): the Galaxy chain's extra trees roll at 1 / Config.ChainOneIn instead.
	local Chance
	if tonumber(OneInOverride) then
		Chance = 1 / math.max(1, tonumber(OneInOverride))
	elseif tonumber(Config.Chance) then
		Chance = tonumber(Config.Chance)
	else
		local OneIn = tonumber(Config.OneIn) or 0
		Chance = OneIn >= 1 and 1 / OneIn or 0
	end
	-- LUCKY LOOT and a following gem pet (GemChance perk) raise it: x1.5 and +10% = 15% becomes ~24.8%.
	Chance = math.clamp(Chance * DropLuck(Player) * (1 + PetBonus(Player, "GemChance")), 0, 1)
	if Chance <= 0 or math.random() >= Chance then
		return
	end

	local Min = math.max(1, math.floor(tonumber(Config.Min) or 1))
	local Max = math.max(Min, math.floor(tonumber(Config.Max) or Min))
	local Amount = math.random(Min, Max)

	-- TOLD FIRST, THEN GRANTED. Remote events to one player arrive in order, so the client's effect
	-- starts holding these gems back from the wallet bar BEFORE the new balance replicates - which is
	-- what lets the count tick up when the gems land rather than the instant they drop.
	if GemDropRemote then
		GemDropRemote:FireClient(Player, ResourceNodeUtils.GetNodePivot(Node).Position, Amount)
	end

	pcall(function()
		Wallet.IncrementCurrency(Player, "Gems", Amount)
	end)
end

-- THE PLAYER'S OWN SWING, and the only path the galaxy chain hangs off.
--
-- It calls ResolveChop DIRECTLY, not through the public ChopNode - which is why hooking the chain into
-- ChopNode did nothing for the player and everything for the hired workers, who DO go through it. The
-- hook belongs here, where "a player swung" is the literal meaning of the function.
-- ---------------------------------------------------------------------------------------------
-- A PLAYER'S SWING NEVER SILENTLY VANISHES (v3.9.259)
-- ---------------------------------------------------------------------------------------------
--
-- Marc: "when i try to chop stuff with my axe sometimes it registers and sometimes it doesn't on high
-- ping". Two gates were throwing real swings away without a word:
--
--   1. The per-player gap. 0.40s on the server against a 0.45s client cadence: any packet that
--      arrived late made the NEXT one look early, and it was dropped. Replaced for player swings by an
--      allowance (Settings.PlayerHitBurst, refilling one per PlayerHitIntervalSeconds) - same
--      sustained ceiling, but jitter no longer costs a hit.
--   2. The per-node lock, which is SHARED WITH WORKERS. A hired rig chopping the same tree locked it
--      for 0.4s per swing and the player's hit inside that window was simply discarded. Now the hit
--      waits out the lock (never more than one lock length) and lands then.
--
-- Workers, galaxy chains, bombs and drills still go straight to ResolveChop with their old gates.

local PlayerHitAllowance = {} -- Player -> { Tokens, Stamp }
local QueuedPlayerHit = {} -- Player -> true while one swing is waiting out a node lock

local function TakePlayerHit(Player)
	local Interval = math.max(0.05, tonumber(Settings.PlayerHitIntervalSeconds) or 0.4)
	local Burst = math.max(1, tonumber(Settings.PlayerHitBurst) or 2)
	local Now = os.clock()

	local State = PlayerHitAllowance[Player]
	if not State then
		State = { Tokens = Burst, Stamp = Now }
		PlayerHitAllowance[Player] = State
	end

	State.Tokens = math.min(Burst, State.Tokens + (Now - State.Stamp) / Interval)
	State.Stamp = Now

	if State.Tokens < 1 then
		return false
	end

	State.Tokens -= 1
	return true
end

-- WHERE THE SWING WAS REALLY THROWN FROM (v3.9.264) [Alex, via Marc: "when you have a fast walkspeed
-- from something like the new enchantment, galaxy axe doesnt always register"].
--
-- The server sees a player's character a round trip late. Standing still that does not matter; running
-- at a tree at Speedy Boots' 32 studs/s it is ~5 studs at 150ms, past DistanceTolerance - so the swing
-- thrown on arrival was refused as out of range, the next one landed, and the galaxy fell came a swing
-- late. Reproduced at 150ms: 4 of 5 run-ups lost their first swing.
--
-- So the reach is also measured from where the player is HEADED: their position pushed along their
-- velocity for their ping plus ReachLagPaddingSeconds (capped at MaxReachLagSeconds). Only used when it
-- is CLOSER to the node, so it helps a player running AT a tree and nobody else; and the velocity is
-- capped at the humanoid's server-set WalkSpeed, so a client cannot claim to be faster than it is.
local function GetReachPosition(Player, Character, Root, Node)
	local Here = Root.Position
	local Velocity = Root.AssemblyLinearVelocity
	local Flat = Vector3.new(Velocity.X, 0, Velocity.Z)
	if Flat.Magnitude < 0.5 then
		return Here
	end

	local Humanoid = Character:FindFirstChildOfClass("Humanoid")
	local Cap = (Humanoid and Humanoid.WalkSpeed or 16) * (tonumber(Settings.ReachSpeedSlack) or 1.1)
	if Flat.Magnitude > Cap then
		Flat = Flat.Unit * Cap
	end

	local Ping = 0
	pcall(function()
		Ping = tonumber(Player:GetNetworkPing()) or 0
	end)
	local Window = math.clamp(Ping + (tonumber(Settings.ReachLagPaddingSeconds) or 0.1), 0,
		tonumber(Settings.MaxReachLagSeconds) or 0.5)

	local Ahead = Here + Flat * Window
	local NodePosition = ResourceNodeUtils.GetNodePivot(Node).Position
	if (Ahead - NodePosition).Magnitude < (Here - NodePosition).Magnitude then
		return Ahead
	end

	return Here
end

-- TELLING THE SWINGER THEIR HIT DID NOT LAND (v3.9.264).
--
-- The client shows its own swing before the server answers (v3.9.259), and used to learn of a refusal
-- only by waiting PredictConfirmSeconds for an answer that never came. For a galaxy swing that showed
-- the whole tree felled, which also stopped the client swinging at that tree again until the wait ran
-- out - a refused galaxy swing cost a second and a half. Measured that way while reproducing Alex's
-- report. Now every path that drops a player's swing says so at once, and the client snaps back and
-- swings again on its next beat.
--
-- Communication.GAME.Resources.ChopRefused is an authored RemoteEvent (created through MCP in Edit).
local function TellRefused(Player, Node)
	if ChopRefusedRemote and typeof(Player) == "Instance" and Player:IsA("Player") and Player.Parent then
		ChopRefusedRemote:FireClient(Player, Node)
	end
end

local function ApplyPlayerChop(Player, Node)
	local Character = Player.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		TellRefused(Player, Node)
		return
	end

	local From = GetReachPosition(Player, Character, Root, Node)

	-- The state moving is the proof the hit landed. A swing refused for range, ownership, debounce or
	-- regrow leaves it untouched, and chaining off a refused hit would fell a plot the player was not
	-- allowed to touch.
	local Before = tonumber(Node:GetAttribute("ResourceState")) or 0
	ResolveChop(Player, Node, From, { DebounceKey = Player, SkipChopperDebounce = true })
	local After = tonumber(Node:GetAttribute("ResourceState")) or 0

	-- Refused for range, ownership, tool tier, regrow or a felled node. Everything below needs a hit.
	if After <= Before then
		TellRefused(Player, Node)
		return
	end

	if After > Before then
		RollGemDrop(Player, Node)
	end

	if After > Before and RunGalaxyChain then
		RunGalaxyChain(Player, Node, From)
	end

	-- ENCHANTMENTS THAT FIRE ON DESTROY - only when this swing is what felled the node you swung at.
	--
	-- CHECKED AFTER THE GALAXY CHAIN, not straight after the first hit. With Galaxy Tools the swing
	-- itself only takes one state and RunGalaxyChain finishes the tree a moment later, so a check made
	-- before it never saw the tree felled - which is why Midas Touch, Booming Bombs and Earthquakes did
	-- nothing for a Galaxy Axe. Once per swing, on the struck node; the chained extras do not roll.
	local MaxState = ResourceNodeUtils.GetMaxState()
	local Final = tonumber(Node:GetAttribute("ResourceState")) or 0
	if After > Before and Before < MaxState and Final >= MaxState then
		pcall(OnPlayerFelled, Player, Node)
	end
end

local function TryChop(Player, Node)
	if typeof(Node) ~= "Instance" or not TrackedNodes[Node] then
		return
	end

	if not TakePlayerHit(Player) then
		TellRefused(Player, Node)
		return
	end

	local LockSeconds = tonumber(Settings.HitDebounceSeconds) or 0.4
	local LockUntil = tonumber(Node:GetAttribute(HIT_LOCK_UNTIL_ATTRIBUTE)) or 0
	local Wait = LockUntil - os.clock()
	if Wait <= 0 then
		ApplyPlayerChop(Player, Node)
		return
	end

	-- One waiting swing per player is enough: the client only sends one per beat anyway, and a second
	-- would be a backlog rather than a lost hit.
	if QueuedPlayerHit[Player] or Wait > LockSeconds + 0.05 then
		TellRefused(Player, Node)
		return
	end

	QueuedPlayerHit[Player] = true
	task.spawn(function()
		-- Twice at most: a worker can re-take the lock in the same frame this one expires.
		for _ = 1, 2 do
			task.wait(math.max(0, Wait) + 0.01)
			Wait = (tonumber(Node:GetAttribute(HIT_LOCK_UNTIL_ATTRIBUTE)) or 0) - os.clock()
			if Wait <= 0 then
				break
			end
		end

		QueuedPlayerHit[Player] = nil
		if Player.Parent and Node.Parent and Wait <= 0 then
			ApplyPlayerChop(Player, Node)
		else
			TellRefused(Player, Node)
		end
	end)
end

-- Entry point for agents that are NOT the player's character - currently hired workers. Credited to
-- Player, so the materials land in their inventory, but ranged and debounced against the agent.
-- Resolved in Start, so a missing one is a warning rather than a load-time crash.
local GalaxyChainRemote = nil

function ResourceNodeService.ChopNode(Player, Node, FromPosition, Options)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return
	end

	-- NO GALAXY CHAIN HERE. Everything that reaches this entry point is something OTHER than the
	-- player's own hands - hired workers, the drill, the rocket barrel, the powers - and none of them
	-- should chain. The player's swing hooks the chain in TryChop instead.
	ResolveChop(Player, Node, FromPosition, Options)
end

-- ---------------------------------------------------------------------------------------------
-- Tools
-- ---------------------------------------------------------------------------------------------

-- Does this player own a pass? One lookup for all of them, asked of PurchaseManager rather than
-- cached: it waits for the ownership load, so an early chop is not answered "no", and a pass bought
-- mid-session takes effect on the next swing with no bookkeeping.
--
-- Resolved lazily to keep RIVET's commerce layer off this module's load path - a require cycle here
-- would take the whole resource system down with it.
function OwnsPass(Player, PassName)
	local Ok, Owned = pcall(function()
		local Server = game:GetService("ServerScriptService"):FindFirstChild("Server")
		local Rivet = Server and Server:FindFirstChild("RIVET")
		local Commerce = Rivet and Rivet:FindFirstChild("Commerce")
		local Module = Commerce and Commerce:FindFirstChild("PurchaseManager")
		if not Module then
			return false
		end
		return require(Module).PlayerOwnsPass(Player, PassName) == true
	end)

	return Ok and Owned == true
end

local function OwnsGalaxyTools(Player)
	if GalaxyToolsConfig.Enabled == false then
		return false
	end

	return OwnsPass(Player, GalaxyToolsConfig.PassName)
end

-- THE GALAXY CHAIN.
--
-- A galaxy swing fells the node that was hit and takes ExtraTargets more with it, instantly.
--
-- CONFINED TO ONE ISLAND. The extras are searched within the STRUCK node's own plot, not within a
-- radius of the player - so standing at a boundary cannot reach across into a neighbour's trees. When
-- helping on a friend's island later, a swing there will chain among THEIR nodes, which is the right
-- behaviour and needs no change: the plot is taken from the node, never from the swinger.
--
-- SAME CATEGORY ONLY, so an axe swing chains to wood and never to the rock behind it.
local function CollectGalaxyChain(Node, Struck, From, Player)
	-- THE STRUCK NODE'S OWN Land, walked up the tree. GetPlotOwner already walks for an Owner value,
	-- but the chain needs the FOLDER to search inside rather than the player who owns it.
	local Land = nil
	local Current = Node.Parent
	while Current and Current ~= workspace do
		if Current.Name == "Land" then
			Land = Current
			break
		end
		Current = Current.Parent
	end

	if not Land then
		return {}
	end

	-- MEASURED FROM THE PLAYER, not from the tree they hit.
	--
	-- Those are different answers: the two nodes nearest a tree can both be behind it, so the chain
	-- fires away from you at things you cannot see. Nearest to the SWINGER is what reads as "the three
	-- in front of me", which is the promise of the tool.
	local Anchor = (typeof(From) == "Vector3") and From or ResourceNodeUtils.GetNodePivot(Node).Position
	local Origin = ResourceNodeUtils.GetNodePivot(Node).Position
	local Radius = tonumber(GalaxyToolsConfig.ChainRadiusStuds) or 40
	local MaxState = ResourceNodeUtils.GetMaxState()

	local Candidates = {}
	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("Model") and Descendant ~= Node then
			local Name = ResourceNodeUtils.GetNodeNameFromInstance(Descendant)
			local Entry = Name and ResourceNodeUtils.GetEntry(Name)
			if Entry and ResourceNodeUtils.IsLiveNodeInstance(Descendant) then
				-- Already a stump: it cannot be felled further, and chaining onto one wastes a target
				-- and fires a beam at wreckage. Same rule the rocket barrel needed.
				local State = tonumber(Descendant:GetAttribute("ResourceState")) or 0
				local SameKind = (GalaxyToolsConfig.SameCategoryOnly == false)
					or (Struck == nil) or (Entry.Category == Struck.Category)

				-- ONLY WHAT THIS PLAYER CAN BREAK (v3.9.264). Bamboo (Axe 2), Cactus (Axe 4) and Birch (Axe 5)
				-- are Wood like the trees, so a level 1 axe could chain onto one: ResolveChop refused it on the
				-- tool tier, the extra was wasted and the player got an "Axe Level N Required" toast for a
				-- node they never swung at. Skipping it here lets the chain take the next breakable one.
				local Breakable = Player == nil or ResourceNodeUtils.CanPlayerBreak(Player, Name)

				if State < MaxState and SameKind and Breakable then
					local Position = ResourceNodeUtils.GetNodePivot(Descendant).Position
					-- Range is still judged from the STRUCK node, so the chain stays a spread around the
					-- swing rather than a reach out from wherever the player happens to stand.
					if (Position - Origin).Magnitude <= Radius then
						table.insert(Candidates, {
							Node = Descendant,
							Distance = (Position - Anchor).Magnitude,
							Position = Position,
						})
					end
				end
			end
		end
	end

	-- NEAREST TO THE PLAYER FIRST.
	table.sort(Candidates, function(A, B)
		return A.Distance < B.Distance
	end)

	local Wanted = math.max(math.floor(tonumber(GalaxyToolsConfig.ExtraTargets) or 2), 0)
	local Chosen = {}
	for Index = 1, math.min(Wanted, #Candidates) do
		table.insert(Chosen, Candidates[Index])
	end

	return Chosen
end

-- Fells the chained nodes outright and tells every client to draw the swing.
--
-- INSTANT MEANS EVERY REMAINING STATE, paid in full. It is done by driving ResolveChop once per state
-- rather than by a shortcut that writes the attribute directly: the payout, the drops, the fruit roll,
-- the achievement marks and the regrow are all in there, and a shortcut would quietly skip the lot.
--
-- The per-node hit lock is cleared between those calls because it exists to stop two CHOPPERS
-- double-hitting one tree, not to stop one swing finishing what it started.
function RunGalaxyChain(Player, Node, FromPosition)
	if GalaxyToolsConfig.Enabled == false or not OwnsGalaxyTools(Player) then
		return
	end

	local Runtime = NodeRuntime[Node]
	local Struck = Runtime and ResourceNodeUtils.GetEntry(Runtime.NodeName)

	-- The extras are looked up first, but an EMPTY result is not a reason to stop.
	--
	-- The tree you actually swung at falls in one hit whether or not anything stood next to it. Bailing
	-- here meant a lone tree took three ordinary swings, so the tool got weaker the moment there was
	-- nothing around to chain to - which is backwards.
	local Chain = CollectGalaxyChain(Node, Struck, FromPosition, Player)

	local MaxState = ResourceNodeUtils.GetMaxState()
	local Struck2 = {}

	-- READ BEFORE ANYTHING IS FELLED. Felling can destroy or restate the model, and GetNodePivot on a
	-- destroyed one returns an identity CFrame - which would put the explosion and the sound at the
	-- world origin instead of on the tree.
	local OriginPosition = ResourceNodeUtils.GetNodePivot(Node).Position

	-- FINISH THE ONE YOU HIT, TOO.
	--
	-- The swing itself only advanced it one state, so without this the tree you actually aimed at takes
	-- three hits while the two beside it fall in one - which reads as the tool working on everything
	-- EXCEPT the thing you swung at.
	--
	-- Driven through ResolveChop like the others, so its remaining states pay out in full rather than
	-- being skipped by writing the attribute.
	if GalaxyToolsConfig.InstantFell ~= false then
		for _ = 1, MaxState do
			local State = tonumber(Node:GetAttribute("ResourceState")) or 0
			if State >= MaxState or not Node.Parent then
				break
			end

			Node:SetAttribute(HIT_LOCK_UNTIL_ATTRIBUTE, 0)
			ResolveChop(Player, Node, FromPosition, {
				SkipDistanceCheck = true,
				DebounceKey = {},
				-- The first hit already started the regrow, which would refuse every hit after it.
				IgnoreRegrowing = true,
				-- Added to the swing's running total rather than replacing it. NOT cleared first: the
				-- player's own swing in TryChop already stamped the first state's yield, and that is the
				-- figure these remaining states are being added to.
				AccumulateStamp = true,
			})
			-- GEMS PER STATE (v3.9.448): a normal axe rolls once per hit, one hit per state. The swing's first
			-- state rolled in ApplyPlayerChop; each further state felled here rolls too, so a tree the
			-- Galaxy Axe fells pays the same gem chances as one chopped down by hand.
			if (tonumber(Node:GetAttribute("ResourceState")) or 0) > State then
				RollGemDrop(Player, Node)
			end
		end
	end

	for _, Entry in ipairs(Chain) do
		local Target = Entry.Node
		table.insert(Struck2, Entry.Position)
		-- For the chained tree's gem roll below: only a tree this chain actually hit rolls.
		local ChainBefore = tonumber(Target:GetAttribute("ResourceState")) or 0

		if GalaxyToolsConfig.InstantFell ~= false then
			-- CLEARED BEFORE THE FIRST STATE, unlike the struck node above. Nothing has stamped this one
			-- yet this swing, so whatever is sitting here is the LAST time it was felled - and accumulating
			-- onto that would pop a number the player never earned.
			Target:SetAttribute("LastChopAmount", 0)
			Target:SetAttribute("LastChopBonus", 1)

			-- Bounded by MaxState rather than "while not felled": a node that refuses a hit for any
			-- reason would otherwise spin this loop forever.
			for _ = 1, MaxState do
				local State = tonumber(Target:GetAttribute("ResourceState")) or 0
				if State >= MaxState or not Target.Parent then
					break
				end

				Target:SetAttribute(HIT_LOCK_UNTIL_ATTRIBUTE, 0)
				-- A FRESH debounce key each time, so the per-chopper cooldown cannot block the second
				-- and third states of the same swing.
				ResolveChop(Player, Target, FromPosition, {
					SkipDistanceCheck = true,
					DebounceKey = {},
					IgnoreRegrowing = true,
					AccumulateStamp = true,
				})
			end
		else
			Target:SetAttribute(HIT_LOCK_UNTIL_ATTRIBUTE, 0)
			ResolveChop(Player, Target, FromPosition, { SkipDistanceCheck = true, DebounceKey = {} })
		end

		-- GEMS FROM CHAINED TREES (v3.9.448, was one roll at ChainOneIn): one roll at the NORMAL chance per
		-- state this chain took off the tree - the same as chopping that tree down by hand. Gems per tree
		-- are now equal for every axe; the Galaxy Axe's edge is speed (three trees a swing), not a
		-- smaller share of the premium currency.
		local Taken = (tonumber(Target:GetAttribute("ResourceState")) or 0) - ChainBefore
		for _ = 1, math.max(0, Taken) do
			RollGemDrop(Player, Target)
		end
	end

	if GalaxyChainRemote then
		-- Fired even with no extras, so the explosion and MagicHit still land on the node you hit. The
		-- client draws a beam per position and simply has none to draw.
		GalaxyChainRemote:FireAllClients(Player, OriginPosition, Struck2)
	end
end

local function GetToolsFolder()
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	return GameAssets and GameAssets:FindFirstChild(Settings.ToolsFolderName)
end

local function IsKnownTool(ToolName)
	-- THE FISHING ROD is a tool with no resource node behind it: it is armed by standing on a dock.
	if FishingConfig.Enabled ~= false and ToolName == FishingConfig.ToolName then
		return true
	end

	for _, Category in pairs(ResourceNodeCatalog.Categories) do
		if Category.Tool == ToolName then
			return true
		end
	end
	return false
end

local function RemoveEquippedTool(Character)
	if not Character then
		return
	end

	for _, Child in ipairs(Character:GetChildren()) do
		if Child:GetAttribute("ResourceTool") then
			Child:Destroy()
		end
	end
end

-- The Model-tool weld math (RightHand.CFrame * RightGripAttachment.CFrame * ToolGrips[Tool], size
-- applied about the Handle) lives in Shared.GAME.Resources.ToolAttachUtils, so the player character
-- and hired workers grip a tool through ONE implementation rather than two copies that can drift.
local function EquipModelToHand(Model, Character, ToolName)
	return ToolAttachUtils.AttachModelTool(Model, Character, ToolName)
end

-- Light server-side sanity check so tools can't be equipped arbitrarily far from any node.
-- Whether a Mega Tree is close enough to justify holding its tool.
--
-- A Mega Tree is NOT a tracked resource node, so the node sweep below cannot see it. Without this the
-- server refused every equip request near the boss: the client still predicted the animation locally,
-- so you swung at the tree empty-handed.
--
-- Measured FLAT against the trunk, the same as everything else that asks how close the boss is.
local function HasMegaTreeInRangeForTool(Character, ToolName)
	if MegaTreeConfig.Enabled == false or (MegaTreeConfig.Tool or "Axe") ~= ToolName then
		return false
	end

	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	local Player = Players:GetPlayerFromCharacter(Character)
	if not Root or not Player then
		return false
	end

	local World = workspace:FindFirstChild("GAME")
	local Plots = World and World:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(Player.Name)
	local Land = Plot and Plot:FindFirstChild("Land")
	if not Land then
		return false
	end

	-- Tolerance on top, so a client that is just inside its own range is never refused by rounding.
	local Range = (tonumber(MegaTreeConfig.ToolEquipRange) or 30) + (Settings.DistanceTolerance or 3)

	for Biome in pairs(BiomeConfig.MegaTreePlots or {}) do
		local Tree = MegaTreeUtils.FindTree(Land, Biome)
		if Tree then
			local Distance = MegaTreeUtils.GetFlatDistance(Tree, Root.Position)
			if Distance and Distance <= Range then
				return true
			end
		end
	end

	return false
end

-- THE MAGIC MEGA TREE ARMS THE PLAYER TOO. v3.9.28.
--
-- ToolEquipController has asked for an axe at the magic island since v3.9.21, and this file had no
-- idea the event existed - it did not mention it once. So every request there fell through to the
-- refusal below, the axe was never parented, and players swung at the boss empty-handed. Reported as
-- "when we break it our axes are invisible", which is what an unarmed swing looks like: the animation
-- still plays, there is simply nothing in the hand.
--
-- ONE TREE IN THE WORLD, not one per plot, so this walks workspace rather than the caller's island -
-- and unlike the Mega Tree above it deliberately does NOT require the player to own anything.
--
-- MEASURED EXACTLY AS THE CLIENT MEASURES IT: flat XZ, off GetBoundingBox rather than the pivot, at
-- MagicEventConfig.ToolEquipRange. The whole bug was a client rule with no server counterpart, and a
-- server rule that tested something subtly different would be the same bug wearing a hat.
--
-- No check that the event is OPEN, for the same reason: the client does not check either, and a
-- disagreement about when the axe may arm is precisely what this is fixing. Arming an axe next to a
-- sunken island costs nothing - the hit itself is still refused by MagicEventService.IsActive.
local function HasMagicTreeInRangeForTool(Character, ToolName)
	if MagicEventConfig.Enabled == false or (MagicEventConfig.Tool or "Axe") ~= ToolName then
		return false
	end

	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return false
	end

	local Island = workspace:FindFirstChild(MagicEventConfig.ModelName or "MagicEvent")
	local Tree = Island and Island:FindFirstChild(MagicEventConfig.TreeName or "Magic_Tree")
	if not Tree then
		return false
	end

	local Ok, Frame = pcall(function()
		return Tree:GetBoundingBox()
	end)
	if not Ok or not Frame then
		return false
	end

	-- Tolerance on top, so a client just inside its own range is never refused by rounding - the same
	-- allowance the Mega Tree check makes.
	local Range = (tonumber(MagicEventConfig.ToolEquipRange) or 80) + (Settings.DistanceTolerance or 3)
	local Distance = (Vector3.new(Frame.Position.X, 0, Frame.Position.Z)
		- Vector3.new(Root.Position.X, 0, Root.Position.Z)).Magnitude

	return Distance <= Range
end

local function HasNodeInRangeForTool(Character, ToolName)
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return false
	end

	local Range = Settings.ToolEquipRange + Settings.DistanceTolerance
	for Node in pairs(TrackedNodes) do
		if ResourceNodeUtils.IsLiveNodeInstance(Node) then
			local NodeName = NodeRuntime[Node] and NodeRuntime[Node].NodeName
			if NodeName and ResourceNodeUtils.GetToolName(NodeName) == ToolName then
				if (ResourceNodeUtils.GetNodePivot(Node).Position - Root.Position).Magnitude <= Range then
					return true
				end
			end
		end
	end

	return false
end

-- The rod's range check: standing on any 5,5 dock tile. Same test the client uses to ask for it.
local function IsOnDockForTool(Character, ToolName)
	if FishingConfig.Enabled == false or ToolName ~= FishingConfig.ToolName then
		return false
	end
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	return Root ~= nil and FishingConfig.IsInZone(Root.Position)
end

local function EquipTool(Player, ToolName)
	local Character = Player.Character
	if not Character then
		return
	end

	if ToolName == nil then
		if EquippedTool[Player] ~= nil then
			EquippedTool[Player] = nil
			RemoveEquippedTool(Character)
		end
		return
	end

	if not IsKnownTool(ToolName) then
		return
	end

	if EquippedTool[Player] == ToolName and Character:FindFirstChild(ToolName) then
		return -- already holding it
	end

	if not HasNodeInRangeForTool(Character, ToolName)
		and not HasMegaTreeInRangeForTool(Character, ToolName)
		and not HasMagicTreeInRangeForTool(Character, ToolName)
		and not IsOnDockForTool(Character, ToolName)
	then
		return
	end

	local Variant = nil
	-- THE GALAXY SKIN, if the player owns the pass.
	--
	-- Resolved at EQUIP time rather than cached: a pass bought mid-session shows on the next swing, and
	-- PlayerOwnsPass waits for the ownership load so an early equip is not answered "no".
	--
	-- NOT FOR THE ROD. There is no galaxy rod, and asking for one would find no template and leave the
	-- player empty-handed on the dock.
	if ToolName ~= FishingConfig.ToolName and GalaxyToolsConfig.Enabled ~= false and OwnsGalaxyTools(Player) then
		Variant = GalaxyToolsConfig.ModelSuffix
	end

	local Template = ToolAttachUtils.GetToolTemplate(ToolName, Variant)
	if not Template then
		warn("ResourceNodeService: missing tool asset Assets.GAME." .. Settings.ToolsFolderName .. "." .. tostring(ToolName))
		return
	end

	RemoveEquippedTool(Character)

	local ToolInstance = Template:Clone()
	-- NAMED FOR THE TOOL, NOT THE TEMPLATE. The skinned model is called "Axe_Galaxy" in the folder, and
	-- the "already holding it" check above looks for a child called "Axe" - so leaving the clone's own
	-- name on it makes that check fail every time, and the tool is torn down and rebuilt on every
	-- proximity tick. Anything else that finds the tool by name breaks the same way.
	ToolInstance.Name = ToolName
	ToolInstance:SetAttribute("ResourceTool", ToolName)
	-- Marked so the client can tell a galaxy tool from a plain one without asking about ownership.
	ToolInstance:SetAttribute("GalaxyTool", Variant ~= nil)

	local Equipped = false

	if ToolInstance:IsA("Tool") then
		ToolInstance.Parent = Character
		Equipped = true
	elseif ToolInstance:IsA("Model") then
		Equipped = EquipModelToHand(ToolInstance, Character, ToolName) == true
	else
		ToolInstance:Destroy()
		return
	end

	-- Only record the tool when it actually landed on the character. Recording it unconditionally left
	-- the server believing the player was armed after a failed equip, and since the client only asks
	-- again when its DESIRED tool changes, the player stayed empty-handed until they walked out of
	-- range and back.
	EquippedTool[Player] = Equipped and ToolName or nil
end

-- ---------------------------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------------------------

local function BindTag(Tag)
	for _, Node in ipairs(CollectionService:GetTagged(Tag)) do
		InitNode(Node)
	end

	CollectionService:GetInstanceAddedSignal(Tag):Connect(InitNode)
	CollectionService:GetInstanceRemovedSignal(Tag):Connect(ReleaseNode)
end

local function OnPlayerRemoving(Player)
	EquippedTool[Player] = nil
	PlayerHitAllowance[Player] = nil
	QueuedPlayerHit[Player] = nil
	for _, Stamps in pairs(LastHitStamp) do
		Stamps[Player] = nil
	end
end

local function OnPlayerAdded(Player)
	Player.CharacterAdded:Connect(function()
		EquippedTool[Player] = nil -- fresh character has no tool; client re-requests by proximity
	end)
end

-- Fells every interactive node within Radius of Position, paying the chopper a multiple of what the
-- remaining hits would normally have yielded. Exposed for ItemSpawnService's bomb, which needs to
-- destroy trees WITHOUT going through the per-hit chop path.
--
-- Routed through the same runtime state and regrow machinery as a normal chop rather than poking
-- attributes directly, so blasted trees behave exactly like felled ones - correct destroyed-state
-- visuals, correct regrow timing, and no desync between the client's view and the server's.
--
-- Returns FelledCount, TotalMaterial.
-- InteractionFilter is OPTIONAL and nil means "everything", so the bomb and the powers that already
-- call this are unaffected. The drill passes "Mine" to take rock and leave trees standing.
function ResourceNodeService.FellNodesInRadius(Player, Position, Radius, MaterialMultiplier, InteractionFilter, MaxCount)
	if typeof(Position) ~= "Vector3" then
		return 0, 0
	end

	local MaxState = ResourceNodeUtils.GetMaxState()
	local Multiplier = math.max(1, tonumber(MaterialMultiplier) or 1)
	local RadiusSquared = (tonumber(Radius) or 0) ^ 2
	local Now = os.clock()

	local FelledCount = 0
	local TotalMaterial = 0

	-- CANDIDATES FIRST, then felled. MaxCount (optional, v3.9.224 for Booming Bombs) keeps only the
	-- NEAREST that many; without it every node in the radius falls exactly as before.
	local Candidates = {}

	for Node in pairs(TrackedNodes) do
		local Runtime = NodeRuntime[Node]

		local PassesFilter = true
		if InteractionFilter and Runtime then
			local FilterEntry = ResourceNodeUtils.GetEntry(Runtime.NodeName)
			PassesFilter = FilterEntry ~= nil and FilterEntry.Interaction == InteractionFilter
		end

		-- The same permission rule the per-hit path uses, for the same reason: a bomb or a drill must
		-- not be a way around it.
		local OwnedByCaller = MayWorkNode(Player, Node)

		if OwnedByCaller and PassesFilter and Runtime and Node.Parent and ResourceNodeUtils.IsInteractive(Runtime.NodeName) then
			local Ok, NodePosition = pcall(function()
				return Node:GetPivot().Position
			end)

			if Ok and (NodePosition - Position).Magnitude ^ 2 <= RadiusSquared and (MaxState - Runtime.State) > 0 then
				table.insert(Candidates, {
					Node = Node,
					Runtime = Runtime,
					Position = NodePosition,
					Distance = (NodePosition - Position).Magnitude,
				})
			end
		end
	end

	local Limit = tonumber(MaxCount)
	if Limit then
		table.sort(Candidates, function(A, B)
			return A.Distance < B.Distance
		end)
	end

	for Index, Candidate in ipairs(Candidates) do
		if Limit and Index > Limit then
			break
		end

		local Node, Runtime, NodePosition = Candidate.Node, Candidate.Runtime, Candidate.Position
		do
			do
				local Remaining = MaxState - Runtime.State

				if Remaining > 0 then
					local Entry = ResourceNodeUtils.GetEntry(Runtime.NodeName)

					-- Pay for the hits that were skipped, so a blast is worth what chopping the tree
					-- down would have been, times the multiplier.
					if Entry and Entry.Material then
						local Min, Max = ResourceNodeUtils.GetMaterialRange(Runtime.NodeName)
						local PerHit = (Min == Max) and Min or ((Min + Max) / 2)
						local Amount = math.floor(PerHit * Remaining * Multiplier)

						if Amount > 0 then
							-- The same rule the per-hit path uses: a blast on somebody else's island pays
							-- THEM, not whoever threw it. Otherwise a bomb would be the way round the
							-- helping rule.
							local BlastRecipient = GetPlotOwner(Node) or Player
							GetInventoryService().GrantItem(BlastRecipient, Entry.Material, Amount, { Source = "ItemSpawnBlast" })
							TotalMaterial += Amount
						end
					end

					Runtime.State = MaxState
					Runtime.LastHit = Now

					-- Blown outward from the blast, so every tree tilts away from the bomb.
					local FlatDelta = Vector3.new(NodePosition.X - Position.X, 0, NodePosition.Z - Position.Z)
					Node:SetAttribute("LastChopDir", FlatDelta.Magnitude > 0.001 and FlatDelta.Unit or Vector3.new(0, 0, 1))
					Node:SetAttribute("LastChopAmount", 0) -- the blast pays in one lump, not per node
					Node:SetAttribute("LastChopBonus", 1)
					Node:SetAttribute("LastChopFruit", "")
					Node:SetAttribute("LastChopAgent", "") -- the player blasted it; clear any worker stamp
					Node:SetAttribute("ResourceState", Runtime.State)

					StartRegrow(Node)
					FelledCount += 1
				end
			end
		end
	end

	return FelledCount, TotalMaterial
end

function ResourceNodeService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local GameCommunication = Communication:WaitForChild("GAME")
	local ResourcesCommunication = GameCommunication:WaitForChild("Resources")
	local RequestChopRemote = ResourcesCommunication:WaitForChild("RequestChop")
GalaxyChainRemote = ResourcesCommunication:WaitForChild("GalaxyChain", 10)
	local EquipToolRemote = ResourcesCommunication:WaitForChild("EquipTool")
	ChopBlockedRemote = ResourcesCommunication:WaitForChild("ChopBlocked")
	ChopRefusedRemote = ResourcesCommunication:FindFirstChild("ChopRefused")
	GemDropRemote = ResourcesCommunication:WaitForChild("GemDrop", 10)

	RequestChopRemote.OnServerEvent:Connect(TryChop)
	EquipToolRemote.OnServerEvent:Connect(EquipTool)

	for _, Tag in ipairs(ResourceNodeUtils.BuildTagList()) do
		BindTag(Tag)
	end

	Players.PlayerAdded:Connect(OnPlayerAdded)
	Players.PlayerRemoving:Connect(OnPlayerRemoving)
	for _, Player in ipairs(Players:GetPlayers()) do
		OnPlayerAdded(Player)
	end

	-- =============================================================================================
	-- THE CARETAKER: un-stick nodes whose regrow was lost
	-- =============================================================================================
	--
	-- A NODE CAN DEAD-END IN TWO WAYS, and both are permanent without this.
	--
	--   1. THE FLAG IS STUCK ON. The regrow thread was abandoned after raising ResourceRegrowing.
	--      Chops are refused while that flag is up (line ~572), and a chop is the ONLY thing that calls
	--      StartRegrow, which is the only thing that clears it. Nothing can ever break the loop.
	--
	--   2. THE NODE IS STUCK FELLED WITH NO FLAG. The thread was abandoned during the initial delay,
	--      before the flag was ever raised. No flag, but ResourceState is still at max - and
	--      WorkerService.IsNodeAvailable rejects a node at max state, so it is just as invisible.
	--
	-- StartRegrow's own comment claims an abandoned task "cannot leave a node protected forever,
	-- whichever way it was abandoned". That guarantee is CIRCULAR: it relies on a future StartRegrow,
	-- which needs a chop, which the flag forbids. This is the thing that actually makes it true.
	--
	-- IT REUSES StartRegrow RATHER THAN HEALING BY HAND. That already clears the flag, bumps the token
	-- so any zombie thread retires on its next check, and steps the state back down. A second recovery
	-- path would be a second thing to keep in step with the first.
	--
	-- CAUSE-AGNOSTIC ON PURPOSE. I could prove the dead end exists but not what abandons a thread - the
	-- error report carries nothing from this file, which argues against an exception being the cause.
	-- Rescuing on SILENCE rather than on a known fault means it works whatever the cause turns out to
	-- be, including one nobody has thought of.
	--
	-- IT WARNS EVERY TIME [Marc]. This should be rare, and the log is the only instrument that tells us
	-- whether the diagnosis was right and how often it bites. If it turns out to be noisy, that is
	-- itself the finding.
	task.spawn(function()
		local SweepSeconds = math.max(tonumber(Settings.RegrowRescueSweepSeconds) or 30, 5)

		while true do
			task.wait(SweepSeconds)

			local RescueAfter = tonumber(Settings.RegrowRescueSeconds) or 120
			local Now = os.clock()
			local MaxState = ResourceNodeUtils.GetMaxState()

			for Node, Runtime in pairs(NodeRuntime) do
				if Node.Parent then
					local Regrowing = Node:GetAttribute(REGROWING_ATTRIBUTE) == true
					local State = tonumber(Node:GetAttribute("ResourceState")) or 0
					local Unworkable = Regrowing or State >= MaxState

					-- No stamp means nothing has ever started a regrow for it, which for an unworkable
					-- node is exactly the second dead end. Treated as infinitely stale.
					local Stamp = tonumber(Runtime.RegrowStamp)
					local Silent = (Stamp == nil) or ((Now - Stamp) > RescueAfter)

					if Unworkable and Silent then
						warn(string.format(
							"[ResourceNodeService] %s stuck %s for %s - restarting its regrow",
							Node:GetFullName(),
							Regrowing and "regrowing" or ("at state " .. tostring(State)),
							Stamp and string.format("%.0fs", Now - Stamp) or "its whole life"))

						StartRegrow(Node)
					end
				end
			end
		end
	end)
end

return ResourceNodeService
