-- MenuGate.luau
-- Debounce for a menu that opens because the player is standing on a pad.
--
-- Wraps the raw "am I inside the hitbox" boolean and hands back a settled one. The caller's poll is
-- unchanged in shape - it still asks every tick and still opens or closes on the answer - so adopting
-- this is one line at the call site rather than a rewrite of the loop.
--
-- ASYMMETRIC ON PURPOSE. Opening is immediate; only the CLOSE waits. See MenuGateConfig for why.
--
-- ONE GATE PER MENU. It answers one question only: does the PAD say open. It holds the state it has
-- DECIDED, which is not the menu's actual Visible.
--
-- WHETHER A MENU THE PLAYER CLOSED BY HAND MAY COME BACK IS THE CALLER'S BUSINESS, deliberately not
-- this module's. Every one of these controllers keeps its own SuppressReopen flag, set on its close
-- button and cleared when the gate reports the player has left - because "closed by hand" and
-- "standing off the pad" are different facts, and folding them together here would make a gate that
-- has to be told about buttons. WorkerMenuController had that flag first; the others copy it.
--
-- API:
--   local Gate = MenuGate.New(Options?)   -- Options.ExitGraceSeconds, Options.ReopenCooldownSeconds
--   Gate:ShouldBeOpen(IsInside) -> boolean
--   Gate:Reset()

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MenuGateConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("MenuGateConfig"))

local MenuGate = {}
MenuGate.__index = MenuGate

function MenuGate.New(Options)
	Options = type(Options) == "table" and Options or {}

	return setmetatable({
		ExitGrace = math.max(0, tonumber(Options.ExitGraceSeconds)
			or tonumber(MenuGateConfig.ExitGraceSeconds) or 0.4),
		ReopenCooldown = math.max(0, tonumber(Options.ReopenCooldownSeconds)
			or tonumber(MenuGateConfig.ReopenCooldownSeconds) or 0.35),

		IsOpen = false,
		OutsideSince = nil,
		ClosedAt = nil,
	}, MenuGate)
end

function MenuGate:Reset()
	self.IsOpen = false
	self.OutsideSince = nil
	self.ClosedAt = nil
end

-- Feed the raw inside-the-hitbox answer, act on what comes back.
function MenuGate:ShouldBeOpen(IsInside)
	local Now = os.clock()

	if IsInside then
		-- Any moment back inside cancels a close in progress. This is the line that absorbs a jump or
		-- a bobbing root: the grace timer never gets to run out.
		self.OutsideSince = nil

		if self.IsOpen then
			return true
		end

		if self.ClosedAt and Now - self.ClosedAt < self.ReopenCooldown then
			return false
		end

		self.IsOpen = true
		return true
	end

	if not self.IsOpen then
		return false
	end

	self.OutsideSince = self.OutsideSince or Now
	if Now - self.OutsideSince < self.ExitGrace then
		return true
	end

	self.IsOpen = false
	self.ClosedAt = Now
	self.OutsideSince = nil
	return false
end

return MenuGate
