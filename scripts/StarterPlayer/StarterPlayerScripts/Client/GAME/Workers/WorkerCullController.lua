-- WorkerCullController.luau
-- Hides OTHER PLAYERS' worker rigs beyond the NPC Simulation Radius setting. v3.9.31.
--
-- YOUR OWN CREW IS NEVER TOUCHED, at any setting (Marc). Your workers are your production, and an
-- island that looks dead because of a graphics option is a bug report, not an optimisation.
--
-- BE HONEST ABOUT WHAT THIS CAN AND CANNOT DO. The server owns worker movement - it walks them with
-- Humanoid:MoveTo - and a client cannot stop that. What a client controls is whether it DRAWS them,
-- so this is a render cull wearing the name of a simulation radius. It is still worth having: a rig is
-- a dozen parts plus a humanoid and an animator, and six islands of five workers is a lot of skinned
-- geometry to draw for people whose islands you are nowhere near.
--
-- LocalTransparencyModifier IS THE RIGHT LEVER, not Transparency. It is a CLIENT-ONLY override that
-- the engine already uses for first-person, so it never replicates and can never be seen by the rig's
-- owner - and it leaves the authored Transparency intact, so restoring is setting it back to 0 rather
-- than remembering what every part used to be.
--
-- HIDING IS EASY TO GET RIGHT AND UNHIDING IS WHERE THIS BREAKS [Alex, v3.9.130: workers not visible on
-- some islands]. A rig this controller fails to restore is invisible until the player rejoins, and
-- nothing in the game will report it - so every path is written to fail TOWARD drawing. Four ways it
-- could strand a rig, all closed:
--
--   THE CACHE WAS BELIEVED OVER THE WORLD. Hidden[Rig] decided whether to act, and a disagreement
--   between it and the rig was therefore permanent. It is now checked against the rig's actual
--   LocalTransparencyModifier, one property read, and the world wins.
--
--   THE CACHE WAS WEAK-KEYED. __mode = "k" lets the collector drop an entry - i.e. forget that a rig is
--   hidden while it still is. Strong now, cleared explicitly.
--
--   Enabled = false RETURNED INSTEAD OF RESTORING, so the switch that turns the feature off was also
--   the one thing guaranteed to make an existing cull permanent.
--
--   A HIDDEN RIG THAT LEFT ITS PLOT FOLDER was never visited again. The sweep now notices what it did
--   not reach and puts it back.
--
-- The rule, for anything added here later: it is always safe to draw a worker that should have been
-- culled, and never safe to leave one hidden.
--
-- API:
--   WorkerCullController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DetailCullConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("DetailCullConfig"))
local DetailCull = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("DetailCull"))

local WorkerCullController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

-- Rigs this controller currently has hidden. [Rig] = { Connection = <DescendantAdded> }, and absence
-- means shown.
--
-- A STRONG TABLE, and that is the point. It was weak-keyed - and a weak key is a cache the collector is
-- ALLOWED to drop. Dropping one here means forgetting that a rig is invisible WHILE IT STILL IS: the
-- next sweep reads "already shown", takes the early return, and that worker is gone for the session with
-- nothing left that would ever look at it again. Entries are removed explicitly when a rig is restored
-- or destroyed, which is the job the weak mode was standing in for.
local Hidden = {}

-- A worker's name tag is a billboard, and billboards ignore part transparency entirely.
local function ApplyOne(Descendant, Shown, Remember)
	if Descendant:IsA("BasePart") or Descendant:IsA("Decal") or Descendant:IsA("Texture") then
		Descendant.LocalTransparencyModifier = Shown and 0 or 1

	elseif Descendant:IsA("BillboardGui") or Descendant:IsA("SurfaceGui") then
		-- PUT BACK WHAT WAS THERE, DO NOT FORCE IT ON.
		--
		-- This was `Descendant.Enabled = Shown`, so un-culling a rig switched ON every billboard in
		-- it - including ones the SERVER had deliberately switched off.
		--
		-- The miner rig ships a name tag reading "OnlyTwentyCharacter's  Miner", and
		-- WorkerService.EnsureBadge disables it server-side the moment the real badge is cloned on.
		-- This handed it straight back. And because this controller only ever touches FOREIGN rigs -
		-- see ForEachForeignRig, which skips the local player's own plot - the island's owner never
		-- saw it and visitors always did. Marc: "you can still see the onlytwentycharacter text, this
		-- is only for other players that are on someone else's island".
		if not Shown then
			if Remember and Remember[Descendant] == nil then
				Remember[Descendant] = Descendant.Enabled
			end
			Descendant.Enabled = false
			return
		end

		-- Only restores what THIS controller turned off. A billboard it never hid is left exactly as
		-- the server has it, which is the whole point.
		local Was = Remember and Remember[Descendant]
		if Was ~= nil then
			Descendant.Enabled = Was
		end
	end
end

local function StopWatching(Rig)
	local Entry = Hidden[Rig]
	if Entry and Entry.Connection then
		Entry.Connection:Disconnect()
	end
end

-- Writes the state out, unconditionally. Nothing here consults the cache - callers decide whether the
-- write is needed, and this is what makes "just do it again" always a safe repair.
local function ApplyRigState(Rig, Shown)
	-- The Enabled values this controller switched off, so showing can put back what was actually
	-- there instead of assuming every billboard belongs on. Carried on the Hidden entry, so it is
	-- created when a rig is hidden and dropped with the entry when it is shown again.
	local Entry = Hidden[Rig]
	local Remember = (Entry and Entry.Billboards) or (not Shown and {}) or nil

	for _, D in ipairs(Rig:GetDescendants()) do
		ApplyOne(D, Shown, Remember)
	end

	StopWatching(Rig)

	if Shown then
		Hidden[Rig] = nil
		return
	end

	-- A RIG CAN GROW PARTS WHILE IT IS HIDDEN - a tool attached when it starts chopping, accessories
	-- applied on spawn - and those arrive fully opaque into a rig nobody is supposed to see. Without
	-- this, a hidden worker is an axe floating over an empty island.
	Hidden[Rig] = {
		Billboards = Remember,
		Connection = Rig.DescendantAdded:Connect(function(Descendant)
			ApplyOne(Descendant, false, Remember)
		end),
	}
end

-- THE CACHE IS CHECKED AGAINST THE WORLD, NEVER TRUSTED ON ITS OWN.
--
-- Every way this has gone wrong is the two disagreeing: an entry dropped, a rig re-parented and picked
-- up again, a descendant loop that errored halfway and left a rig half-applied. The old version took the
-- cache's word for it and returned, so a disagreement was permanent by construction.
--
-- Sample is one part of the rig - the caller already resolved its root - so this costs a single property
-- read, not a second walk.
local function SetRigShown(Rig, Shown, Sample)
	if (Hidden[Rig] == nil) == Shown then
		-- The cache agrees. Believe it only if the rig does too.
		if not (Sample and Sample:IsA("BasePart")) then
			return
		end

		local LooksShown = Sample.LocalTransparencyModifier < 0.5
		if LooksShown == Shown then
			return
		end
	end

	ApplyRigState(Rig, Shown)
end

-- Every worker rig in the world that is NOT on the local player's island, with the plot it belongs to.
--
-- Ownership comes from the PLOT FOLDER the rig sits under. WorkerService parents rigs into the plot
-- model, so walking up to the plot is the same definition of ownership everything else here uses.
--
-- TWO LEVELS DEEP, NOT THE WHOLE ISLAND (v3.9.265) [Marc: "why are the worker and golden farmer
-- movements so choppy especially in client"]. This used to GetDescendants() every other player's plot
-- on every sweep - 11,441 instances per expanded island, ~6ms each on a desktop, twice a second, for
-- each island in the server. On a phone in a full server that was a stall every half second, and the
-- walking rigs were what showed it. Studio never did: a solo test has no foreign islands to walk.
--
-- Rigs live in exactly two places: <Plot>.Workers.<Rig> (WorkerService) and <Plot>.GoldFarmer_<name>
-- (GoldFarmerService). Checking the plot's children and their children covers both, and stays correct
-- if another rig is parented the same way - about a hundred instances per island instead of eleven
-- thousand. A rig buried deeper (a shop NPC inside a tile) is no longer culled; the sweep's restore pass
-- shows any it had hidden before, which is the safe direction.
local function ForEachForeignRig(Callback)
	local World = workspace:FindFirstChild("GAME")
	local Plots = World and World:FindFirstChild("Plots")
	if not Plots then
		return
	end

	-- A rig is a Model with a Humanoid. Cheaper than a name convention and it cannot drift when a
	-- worker model is renamed.
	local function Consider(Instance)
		if Instance:IsA("Model") and Instance:FindFirstChildOfClass("Humanoid") then
			Callback(Instance)
			return true
		end
		return false
	end

	for _, Plot in ipairs(Plots:GetChildren()) do
		if Plot.Name ~= LocalPlayer.Name then
			for _, Child in ipairs(Plot:GetChildren()) do
				-- A rig's own children are its limbs; only containers are worth looking inside.
				if not Consider(Child) and (Child:IsA("Folder") or Child:IsA("Model")) then
					for _, Grandchild in ipairs(Child:GetChildren()) do
						Consider(Grandchild)
					end
				end
			end
		end
	end
end

local function Sweep()
	-- DISABLED MEANS EVERYTHING COMES BACK, not "stop looking".
	--
	-- This used to return here, which made the switch meant to TURN THE FEATURE OFF the very thing that
	-- made it permanent: every rig already hidden stayed hidden for the rest of the session, and the
	-- obvious way to test whether this controller was the culprit was guaranteed not to clear it.
	local Off = DetailCullConfig.Enabled == false

	local Radius = DetailCull.NpcRadius()
	local Slack = tonumber(DetailCullConfig.Hysteresis) or 40

	-- Which rigs this sweep actually reached, so the pass below can find the ones it did not.
	local Seen = {}

	local function Apply(Rig)
		Seen[Rig] = true

		local Root = Rig:FindFirstChild("HumanoidRootPart") or Rig.PrimaryPart
		if not Root then
			return
		end

		if Off then
			SetRigShown(Rig, true, Root)
			return
		end

		-- Hysteresis on the far edge, so a worker pacing across the boundary does not flicker.
		local Limit = Radius
		if Hidden[Rig] == nil then
			Limit += Slack
		end

		SetRigShown(Rig, DetailCull.IsNear(Root.Position, Limit), Root)
	end

	-- PER RIG, so one bad rig cannot strand every rig after it in the iteration. The outer pcall in
	-- Start catches an error, but by then the rest of the sweep has already been skipped - and the rigs
	-- it skipped are exactly the ones left invisible.
	ForEachForeignRig(function(Rig)
		pcall(Apply, Rig)
	end)

	-- ANYTHING WE HID THAT THIS SWEEP NO LONGER REACHES.
	--
	-- ForEachForeignRig only finds rigs under workspace.GAME.Plots.<name>, so a rig that leaves that
	-- tree - reparented, a plot torn down and rebuilt by UnloadPlayer/LoadPlayer, an owner who left and
	-- rejoined - is still in the world, still invisible, and unreachable by everything above. It would
	-- never have been looked at again.
	--
	-- Keys are only ever REMOVED here, never added, which is why mutating during pairs() is safe.
	for Rig in pairs(Hidden) do
		if not Seen[Rig] then
			if Rig.Parent then
				ApplyRigState(Rig, true)
			else
				-- Destroyed. Drop the entry and its connection rather than holding the rig alive in a
				-- table that is no longer weak.
				StopWatching(Rig)
				Hidden[Rig] = nil
			end
		end
	end
end

function WorkerCullController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		while true do
			task.wait(tonumber(DetailCullConfig.SweepSeconds) or 0.5)

			-- Swallowed rather than allowed to kill the loop: this is the only thing that ever puts a
			-- rig back, so an error here would leave somebody's workers invisible for the session.
			local Ok, Error = pcall(Sweep)
			if not Ok then
				warn("[WorkerCullController] sweep: " .. tostring(Error))
			end
		end
	end)
end

return WorkerCullController
