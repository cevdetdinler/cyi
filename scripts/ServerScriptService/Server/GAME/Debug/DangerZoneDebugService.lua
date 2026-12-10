-- DangerZoneDebugService.lua
-- Server half of the /danger-zone-debug developer command.
--
-- Shows every danger zone in the world at 0.5 transparency, and hides them again. A danger zone is a
-- Part carrying a PathfindingModifier labelled DangerZone - see DangerZoneDebugConfig for why the
-- LABEL is the thing looked for rather than the part's name.
--
-- IT REVEALS THE REAL PARTS rather than drawing copies of them, unlike /show-paths which has nothing
-- to reveal and must draw. A copy would have to track its original's position and would drift the
-- moment a tile moved; the authored part is already exactly the volume the pathfinder reads.
--
-- WHICH MAKES PUTTING IT BACK THE WHOLE JOB. Every part it touches carries its original Transparency,
-- Color and Material in an attribute until it is hidden again, so a zone is restored to what it was
-- authored as rather than to a guess - and a zone shown twice cannot save 0.5 as its own original.
-- Start() forces the whole thing OFF, so a server that came up mid-debug is clean.
--
-- SERVER-SIDE ON PURPOSE, like the other three: the gate belongs here, and revealing the zones for
-- everyone is the honest behaviour when two people are debugging the same island together.
--
-- ACCESS IS CHECKED HERE, NOT IN THE CONTROLLER. The client half only forwards a chat command; firing
-- the remote by hand gets the same answer as typing it.
--
-- API:
--   DangerZoneDebugService.Start()
--   DangerZoneDebugService.Set(Player, Enabled?) -> boolean Ok, boolean|string StateOrReason

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DangerZoneDebugConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("DangerZoneDebugConfig"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local DangerZoneDebugService = {}

local IsStarted = false
local IsShowing = false
local LastUseClock = {}
-- Lives only while zones are shown, so a tile bought mid-debug reveals its zones too. Without it the
-- command looks broken in exactly the situation it is most useful: watching a rig route around a
-- newly unlocked plot.
local AddedConnection = nil

local function GetZoneParts()
	local Label = DangerZoneDebugConfig.ModifierLabel or "DangerZone"
	local Parts = {}

	for _, Descendant in ipairs(workspace:GetDescendants()) do
		if Descendant:IsA("PathfindingModifier") and Descendant.Label == Label then
			local Part = Descendant.Parent
			if Part and Part:IsA("BasePart") then
				Parts[#Parts + 1] = Part
			end
		end
	end

	return Parts
end

-- What the part looked like before, packed into one attribute so it travels with the part - including
-- through a reparent - rather than living in a table this module would have to keep in step with the
-- world.
local function Show(Part)
	local Attribute = DangerZoneDebugConfig.SavedAttribute or "DangerZoneDebugSaved"
	if Part:GetAttribute(Attribute) ~= nil then
		return false -- already shown; saving again would record the debug look as the original
	end

	Part:SetAttribute(Attribute, string.format("%f|%f|%f|%f|%s",
		Part.Transparency, Part.Color.R, Part.Color.G, Part.Color.B, Part.Material.Name))

	Part.Transparency = tonumber(DangerZoneDebugConfig.Transparency) or 0.5
	if typeof(DangerZoneDebugConfig.Color) == "Color3" then
		Part.Color = DangerZoneDebugConfig.Color
	end
	if typeof(DangerZoneDebugConfig.Material) == "EnumItem" then
		Part.Material = DangerZoneDebugConfig.Material
	end

	return true
end

local function Hide(Part)
	local Attribute = DangerZoneDebugConfig.SavedAttribute or "DangerZoneDebugSaved"
	local Saved = Part:GetAttribute(Attribute)
	if type(Saved) ~= "string" then
		return false
	end

	local Transparency, R, G, B, Material = Saved:match("^([^|]+)|([^|]+)|([^|]+)|([^|]+)|(.+)$")
	if Transparency then
		Part.Transparency = tonumber(Transparency) or 1
		Part.Color = Color3.new(tonumber(R) or 1, tonumber(G) or 0, tonumber(B) or 0)
		-- pcall'd alone: an unreadable material name must not cost the part its transparency, which is
		-- the half of this that is actually visible.
		pcall(function()
			Part.Material = Enum.Material[Material]
		end)
	end

	Part:SetAttribute(Attribute, nil)
	return true
end

-- Every zone in the world, whether or not this session is the one that showed it. Sweeping by the
-- ATTRIBUTE rather than by the modifier as well, so a zone whose modifier was removed while it was
-- visible still gets put back instead of being left glowing for ever.
local function HideAll()
	local Attribute = DangerZoneDebugConfig.SavedAttribute or "DangerZoneDebugSaved"
	local Count = 0

	for _, Descendant in ipairs(workspace:GetDescendants()) do
		if Descendant:IsA("BasePart") and Descendant:GetAttribute(Attribute) ~= nil then
			if Hide(Descendant) then
				Count += 1
			end
		end
	end

	return Count
end

function DangerZoneDebugService.IsAllowed(Player)
	if DangerZoneDebugConfig.Enabled == false then
		return false, "Disabled"
	end

	if DangerZoneDebugConfig.StudioAlwaysAllowed ~= false and RunService:IsStudio() then
		return true
	end

	local Allowed = DangerZoneDebugConfig.AllowedUserIds
	if type(Allowed) == "table" and table.find(Allowed, Player.UserId) then
		return true
	end

	return false, "NotAllowed"
end

-- Enabled nil means TOGGLE, which is what a bare "/danger-zone-debug" sends.
function DangerZoneDebugService.Set(Player, Enabled)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return false, "BadPlayer"
	end

	local Allowed, DeniedReason = DangerZoneDebugService.IsAllowed(Player)
	if not Allowed then
		return false, DeniedReason
	end

	local Now = os.clock()
	local Last = LastUseClock[Player]
	if Last and Now - Last < (tonumber(DangerZoneDebugConfig.DebounceSeconds) or 0.5) then
		return false, "Debounced"
	end
	LastUseClock[Player] = Now

	local Target = Enabled
	if Target == nil then
		Target = not IsShowing
	end

	local Count = 0

	if Target then
		for _, Part in ipairs(GetZoneParts()) do
			Show(Part)
			Count += 1
		end

		if not AddedConnection then
			AddedConnection = workspace.DescendantAdded:Connect(function(Descendant)
				if not IsShowing or not Descendant:IsA("PathfindingModifier") then
					return
				end
				if Descendant.Label ~= (DangerZoneDebugConfig.ModifierLabel or "DangerZone") then
					return
				end
				-- Deferred: a tile is cloned in whole and the modifier can arrive before its part is
				-- parented, so reading Parent on this frame would find nothing.
				task.defer(function()
					local Part = Descendant.Parent
					if IsShowing and Part and Part:IsA("BasePart") and Part:IsDescendantOf(workspace) then
						Show(Part)
					end
				end)
			end)
		end
	else
		if AddedConnection then
			AddedConnection:Disconnect()
			AddedConnection = nil
		end
		Count = HideAll()
	end

	IsShowing = Target

	if DangerZoneDebugConfig.LogToOutput ~= false then
		print(("DangerZoneDebugService: %s turned danger zones %s (%d zones)")
			:format(Player.Name, Target and "ON" or "OFF", Count))
	end

	ToastsService:SpawnNotification(
		Target and string.format(DangerZoneDebugConfig.ToastOnMessage or "Danger zones: ON (%d)", Count)
			or (DangerZoneDebugConfig.ToastOffMessage or "Danger zones: OFF"),
		DangerZoneDebugConfig.ToastSeconds or 3,
		Target and DangerZoneDebugConfig.ToastOnColor or DangerZoneDebugConfig.ToastOffColor,
		Player
	)

	return true, Target
end

function DangerZoneDebugService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	-- Never left on across a server start, the same rule /show-paths follows: this is a debugging state,
	-- and a fresh server with red boxes standing on every plot would be baffling. It also sweeps up any
	-- zone left saved by a session that ended without a matching OFF.
	IsShowing = false
	HideAll()

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local DebugCommunication = Communication:WaitForChild("GAME"):WaitForChild("Debug")
	local Remote = DebugCommunication:WaitForChild("DangerZoneDebug")

	Remote.OnServerEvent:Connect(function(Player, Requested)
		-- Only ever nil or a boolean reaches Set; anything else a client sends is treated as a toggle.
		local Enabled = nil
		if typeof(Requested) == "boolean" then
			Enabled = Requested
		end

		local Success, Reason = DangerZoneDebugService.Set(Player, Enabled)

		-- Only a REFUSED request says so. A debounced one is the player's own second press.
		if not Success and Reason == "NotAllowed" then
			ToastsService:SpawnNotification(
				DangerZoneDebugConfig.ToastDeniedMessage or "You can't use that command",
				DangerZoneDebugConfig.ToastSeconds or 3,
				DangerZoneDebugConfig.ToastDeniedColor,
				Player
			)
		end
	end)

	Players.PlayerRemoving:Connect(function(Player)
		LastUseClock[Player] = nil
	end)
end

return DangerZoneDebugService
