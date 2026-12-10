-- WorldButtonManager.lua 
-- Client-only floor button visuals + click/step handling + hold/nohold looping + attention FX
-- 
-- OVERVIEW:
--   Track, Animate, Lock, and Detect floor buttons
-- 
-- 
-- TAGS:
--   Global usable:      DynamicFloorButton_Global
--   Local usable:       DynamicFloorButton   (only active if under a registered root)
--
--   Per-button behavior:
--     DFB_NOCLICK, DFB_NOSTEP
--     DFB_HOLD, DFB_NOHOLD
--     DFB_CUSTOMCOOLDOWN + Attribute "CustomCooldown" (number)
--     DFB_CUSTOMHELDTIME + Attribute "CustomHeldTime" (number 0..0.5)
--     DFB_ANIM_BASIC, DFB_ANIM_TACTILE, DFB_ANIM_SQUISHY, DFB_ANIM_JELLY
--     DFB_LIGHTEN / DFB_LIGTHEN, DFB_DARKEN, DFB_GLOW
--     DFB_HIGHLIGHT_ALL, DFB_HIGHLIGHT_TOP
--
-- Public API:
--   Manager.Start(config?)
--   Manager.RegisterRoot(rootInstance) / Manager.UnregisterRoot(rootInstance)
--   Manager.SetDefaultAnimType("BASIC"|"TACTILE"|"SQUISHY"|"JELLY")
--   Manager.SetDefaultHoldable(boolean)
--   Manager.SetDefaultCooldown(seconds)
--   Manager.SetDefaultNoHoldPressDuration(seconds 0..0.5)
--   Manager.SetDefaultPressColorMode("DARKEN"|"LIGHTEN")
--   Manager.SetDefaultLightenMode(boolean)
--   Manager.SetDefaultHighlightMode("ALL"|"TOP")
--   Manager.SetEnabled(model, boolean) / Manager.Enable(model) / Manager.Disable(model) / Manager.IsEnabled(model)
--   Manager.GetButtons() -> {Model}
--   Manager.FindClosestButton(position?, maxDist?) -> Model?
--   watch = Manager.WatchButtonActivated(model, callback(model, source, activationType, when), {When="PRESS"|"RELEASE"|"BOTH"})
--          default When is "PRESS"
--   Manager.UnwatchButtonActivated(watch)
--
-- Attention (stackable): (CALLS ATTENTION TO A BUTTON)
--   id = Manager.Pulse(model,  {speed=1, loops=1, untilPressed=false, untilStop=false})
--   id = Manager.Vibrate(model,{speed=1, loops=1, untilPressed=false, untilStop=false})
--   id = Manager.Shine(model,  {speed=1, loops=1, untilPressed=false, untilStop=false})
--   Manager.StopAttention(model, id)
--   Manager.StopAllAttention(model)
--
-- Signals:
--   Manager.Pressed:   Fires (model, source) when a press begins ("CLICK"|"STEP"|"AUTO"|"HOLD")
--   Manager.Released:  Fires (model, source) when a release begins
--   Manager.Activated: Fires (model, source) each NOHOLD pulse press cycle (good for “repeated while held” logic)

-- Local scope example (from another LocalScript):
--   local Manager = require(ReplicatedStorage.Shared.Framework.FrontEndServices.WorldButtonManager)
--   Manager.Start()
--   local playerPlotRoot = workspace:WaitForChild("PlayerPlots"):WaitForChild(Players.LocalPlayer.Name)
--   Manager.RegisterRoot(playerPlotRoot) -- enables models tagged "DynamicFloorButton" under this root
--
-- Optional server bridge (client listens only if RemoteEvent exists; this script never creates it):
--   Remote name default: "WorldButtonManager_ServerBridge" (legacy "DynamicFloorButtonManager_ServerBridge" and "DynamicFloorButtonService_ServerBridge" also supported)
--   OnClientEvent payload examples:
--     { action = "LOCK", model = buttonModel }                  -- lock one
--     { action = "UNLOCK", models = {buttonA, buttonB} }        -- unlock many
--     { action = "SET_LOCKED", targets = {buttonA}, locked=true }
--     { action = "ATTENTION", kind="PULSE", targets={buttonA, buttonB}, opts={speed=1, loops=3.5, untilPressed=true}, serverAttentionId="fx1" }
--     { action = "STOP_ATTENTION", targets={buttonA}, serverAttentionId="fx1" }
--     { action = "STOP_ALL_ATTENTION", target="ALL" }

-- SERVER USAGE EXAMPLES:
---- lock one
--Remote:FireClient(player, { action = "LOCK", model = buttonModel })

---- unlock multiple
--Remote:FireClient(player, { action = "UNLOCK", models = {buttonA, buttonB} })

---- start attention with full opts and server id
--Remote:FireClient(player, {
--	action = "ATTENTION",
--	kind = "PULSE",
--	targets = {buttonA, buttonB},
--	opts = { speed = 1, loops = 3.5, untilPressed = true, untilStop = false },
--	serverAttentionId = "fx_wave_01",
--})

---- stop same attention id on one button
--Remote:FireClient(player, {
--	action = "STOP_ATTENTION",
--	model = buttonA,
--	serverAttentionId = "fx_wave_01",
--})


local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local UiSfx = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UiSfx"))

local LocalPlayer = Players.LocalPlayer

-- =========================
-- SETTINGS
-- =========================

local DEBUG = false

-- SelectionHighlight settings (local, created in code)
local HIGHLIGHT_DEPTH_MODE = Enum.HighlightDepthMode.Occluded
local HIGHLIGHT_FILL_COLOR = Color3.fromRGB(255, 248, 143)
local HIGHLIGHT_FILL_TRANSPARENCY = 0.5
local HIGHLIGHT_OUTLINE_COLOR = Color3.fromRGB(255, 255, 255)
local HIGHLIGHT_OUTLINE_TRANSPARENCY = 0

-- BASIC animation must match your original exact math + tween style
local TWEEN_BASIC_TRANSFORM = TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local TWEEN_BASIC_COLOR = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local TWEEN_JELLY_PRESS_TRANSFORM = TweenInfo.new(0.34, Enum.EasingStyle.Elastic, Enum.EasingDirection.Out)
local TWEEN_JELLY_PRESS_COLOR = TweenInfo.new(0.26, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local TWEEN_JELLY_RELEASE_TRANSFORM = TweenInfo.new(0.42, Enum.EasingStyle.Elastic, Enum.EasingDirection.Out)
local TWEEN_JELLY_RELEASE_COLOR = TweenInfo.new(0.34, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

-- Resolve parts when tag replicates before children
local PART_RESOLVE_TIMEOUT = 6.0
local PART_RESOLVE_STEP = 0.08
local STREAMING_RETRY_DELAY = 2.0

-- Disabled: “depressed animation but dark value”
local DISABLED_V = 40 / 255

-- NOHOLD press->release timing
local DEFAULT_NOHOLD_PRESS_DURATION = 0.08

-- Attention defaults
local ATTENTION_DEFAULT_LOOPS = 1
local ATTENTION_DEFAULT_SPEED = 1 -- loops/sec
local ATTENTION_PULSE_SCALE = 0.085
local ATTENTION_BASE_PULSE_RATIO = 0.42
local ATTENTION_PULSE_Y_STRETCH = 0.18
local ATTENTION_PULSE_JELLY_FREQ = 2.35
local ATTENTION_PULSE_JELLY_WEIGHT = 0.35
local ATTENTION_SHINE_V_ADD = 0.22
-- Decay window used when any attention handle is stopped or finishes mid-wave.
local ATTENTION_STOP_SMOOTH_TIME = 0.16
local ATTENTION_VIBRATE_POS = 0.05
local ATTENTION_VIBRATE_ROT = math.rad(0.9)

local DEFAULT_CLICK_DISTANCE = 32
local DEFAULT_SERVER_BRIDGE_REMOTE_NAME = "WorldButtonManager_ServerBridge"
local LEGACY_SERVER_BRIDGE_REMOTE_NAME = "DynamicFloorButtonManager_ServerBridge"
local OLDER_LEGACY_SERVER_BRIDGE_REMOTE_NAME = "DynamicFloorButtonService_ServerBridge"

local BASIC_PRESS_DARKEN_DELTA_V = 130 / 255
local TACTILE_PRESS_DARKEN_DELTA_V = 90 / 255
local SQUISHY_PRESS_DARKEN_DELTA_V = 90 / 255
local JELLY_PRESS_DARKEN_DELTA_V = 90 / 255
local PRESS_LIGHTEN_TO_WHITE_PERCENT = 0.40 -- same brighten amount across all animation types

-- =========================
-- TAGS / ATTRS
-- =========================

local TAG_GLOBAL = "DynamicFloorButton_Global"
local TAG_LOCAL = "DynamicFloorButton"

local TAG_NOCLICK = "DFB_NOCLICK"
local TAG_NOSTEP = "DFB_NOSTEP"

local TAG_HOLD = "DFB_HOLD"
local TAG_NOHOLD = "DFB_NOHOLD"

local TAG_CUSTOMCOOLDOWN = "DFB_CUSTOMCOOLDOWN"
local ATTR_CUSTOMCOOLDOWN = "CustomCooldown"
local TAG_CUSTOMHELDTIME = "DFB_CUSTOMHELDTIME"
local ATTR_CUSTOMHELDTIME = "CustomHeldTime"

local TAG_ANIM_BASIC = "DFB_ANIM_BASIC"
local TAG_ANIM_TACTILE = "DFB_ANIM_TACTILE"
local TAG_ANIM_SQUISHY = "DFB_ANIM_SQUISHY"
local TAG_ANIM_JELLY = "DFB_ANIM_JELLY"

local TAG_LIGHTEN = "DFB_LIGHTEN"
local TAG_LIGHTEN_LEGACY = "DFB_LIGTHEN"
local TAG_DARKEN = "DFB_DARKEN"
local TAG_GLOW = "DFB_GLOW"

local TAG_HIGHLIGHT_ALL = "DFB_HIGHLIGHT_ALL"
local TAG_HIGHLIGHT_TOP = "DFB_HIGHLIGHT_TOP"

-- =========================
-- Tiny Signal
-- =========================

local function newSignal()
	local sig = {}
	local listeners = {}
	local nextId = 0
	local alive = true

	function sig:Connect(fn)
		if not alive then
			return { Disconnect = function() end }
		end
		nextId += 1
		local id = nextId
		listeners[id] = fn
		return {
			Disconnect = function()
				listeners[id] = nil
			end,
		}
	end

	function sig:Fire(...)
		if not alive then return end
		for _, fn in pairs(listeners) do
			task.spawn(fn, ...)
		end
	end

	function sig:Destroy()
		alive = false
		table.clear(listeners)
	end

	return sig
end

-- =========================
-- Helpers
-- =========================

local function dprint(...)
	if DEBUG then
		print("[DFB]", ...)
	end
end

local function clamp01(x)
	if x < 0 then return 0 end
	if x > 1 then return 1 end
	return x
end

local function disconnectAll(conns)
	for _, c in ipairs(conns) do
		if c.Connected then c:Disconnect() end
	end
	table.clear(conns)
end

local function normalizePressColorMode(v)
	if typeof(v) ~= "string" then
		return nil
	end
	local t = string.upper(v)
	if t == "DARKEN" or t == "LIGHTEN" then
		return t
	end
	return nil
end

local function normalizeAnimType(v)
	if typeof(v) ~= "string" then
		return nil
	end
	local t = string.upper(v)
	if t == "BASIC" or t == "TACTILE" or t == "SQUISHY" or t == "JELLY" then
		return t
	end
	return nil
end

local function normalizeHighlightMode(v)
	if typeof(v) ~= "string" then
		return nil
	end
	local t = string.upper(v)
	if t == "ALL" or t == "TOP" then
		return t
	end
	return nil
end

local function computeDisabledColor(orig)
	local h, s, _ = orig:ToHSV()
	return Color3.fromHSV(h, s, DISABLED_V)
end

-- BASIC (exact from old module)
local function computeBasicPressedTransform(origSize, origCFrame)
	local newSize = Vector3.new(origSize.X * 1.005, origSize.Y * 0.5, origSize.Z * 1.005)
	local deltaY = origSize.Y - newSize.Y
	local newCFrame = origCFrame * CFrame.new(0, -deltaY / 2, 0)
	return newSize, newCFrame
end

local function anchoredCFrameFromSize(origSize, origCFrame, targetSize)
	local deltaY = origSize.Y - targetSize.Y
	return origCFrame * CFrame.new(0, -deltaY / 2, 0)
end

local function applyBaseSquishOffsetToTopCF(topCF, origBaseSize, targetBaseSize)
	if not (origBaseSize and targetBaseSize) then
		return topCF
	end
	local baseDeltaY = origBaseSize.Y - targetBaseSize.Y
	return topCF * CFrame.new(0, -(baseDeltaY / 2), 0)
end

local function darkenColorByValue(orig, deltaV)
	local h, s, v = orig:ToHSV()
	return Color3.fromHSV(h, s, math.clamp(v - deltaV, 0, 1))
end

local function blendColorTowardWhite(orig, percent)
	local t = clamp01(percent)
	return Color3.new(
		orig.R + (1 - orig.R) * t,
		orig.G + (1 - orig.G) * t,
		orig.B + (1 - orig.B) * t
	)
end

local function isPressModeBright(mode)
	return mode == "LIGHTEN" or mode == "GLOW"
end

local function computeBasicPressedColor(orig, pressMode)
	if isPressModeBright(pressMode) then
		return blendColorTowardWhite(orig, PRESS_LIGHTEN_TO_WHITE_PERCENT)
	end
	return darkenColorByValue(orig, BASIC_PRESS_DARKEN_DELTA_V)
end

-- TACTILE
local function computeTactilePressedTransform(origSize, origCFrame)
	local newSize = Vector3.new(origSize.X * 1.02, origSize.Y * 0.35, origSize.Z * 1.02)
	local deltaY = origSize.Y - newSize.Y
	local newCFrame = origCFrame * CFrame.new(0, -deltaY / 2, 0)
	return newSize, newCFrame
end

local function computeTactilePressedColor(orig, pressMode)
	if isPressModeBright(pressMode) then
		return blendColorTowardWhite(orig, PRESS_LIGHTEN_TO_WHITE_PERCENT)
	end
	return darkenColorByValue(orig, TACTILE_PRESS_DARKEN_DELTA_V)
end

local function computeSquishyPressedTopTransform(origSize, origCFrame)
	local newSize = Vector3.new(origSize.X * 1.03, origSize.Y * 0.30, origSize.Z * 1.03)
	local deltaY = origSize.Y - newSize.Y
	local newCFrame = origCFrame * CFrame.new(0, -deltaY / 2, 0)
	return newSize, newCFrame
end

local function computeSquishyPressedBaseTransform(origSize, origCFrame)
	local newSize = Vector3.new(origSize.X * 1.12, origSize.Y * 0.84, origSize.Z * 1.12)
	local deltaY = origSize.Y - newSize.Y
	local newCFrame = origCFrame * CFrame.new(0, -deltaY / 2, 0)
	return newSize, newCFrame
end

local function computeSquishyPressedColor(orig, pressMode)
	if isPressModeBright(pressMode) then
		return blendColorTowardWhite(orig, PRESS_LIGHTEN_TO_WHITE_PERCENT)
	end
	return darkenColorByValue(orig, SQUISHY_PRESS_DARKEN_DELTA_V)
end

local function computeJellyPressedTopTransform(origSize, origCFrame)
	local newSize = Vector3.new(origSize.X * 1.035, origSize.Y * 0.28, origSize.Z * 1.035)
	local deltaY = origSize.Y - newSize.Y
	local newCFrame = origCFrame * CFrame.new(0, -deltaY / 2, 0)
	return newSize, newCFrame
end

local function computeJellyPressedBaseTransform(origSize, origCFrame)
	local newSize = Vector3.new(origSize.X * 1.14, origSize.Y * 0.82, origSize.Z * 1.14)
	local deltaY = origSize.Y - newSize.Y
	local newCFrame = origCFrame * CFrame.new(0, -deltaY / 2, 0)
	return newSize, newCFrame
end

local function computeJellyPressedColor(orig, pressMode)
	if isPressModeBright(pressMode) then
		return blendColorTowardWhite(orig, PRESS_LIGHTEN_TO_WHITE_PERCENT)
	end
	return darkenColorByValue(orig, JELLY_PRESS_DARKEN_DELTA_V)
end

local function findPartByName(root, wantedName)
	local direct = root:FindFirstChild(wantedName)
	if direct and direct:IsA("BasePart") then return direct end

	local rec = root:FindFirstChild(wantedName, true)
	if rec and rec:IsA("BasePart") then return rec end

	local want = string.lower(wantedName)
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("BasePart") and string.lower(d.Name) == want then
			return d
		end
	end
	return nil
end

local function fallbackPickTopBase(model)
	local parts = {}
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") then
			table.insert(parts, d)
		end
	end
	if #parts == 0 then return nil, nil end

	table.sort(parts, function(a, b)
		return a.Position.Y > b.Position.Y
	end)
	local top = parts[1]

	local base = nil
	if #parts >= 2 then
		table.sort(parts, function(a, b)
			return a.Position.Y < b.Position.Y
		end)
		base = parts[1]
		if base == top and #parts >= 2 then
			base = parts[2]
		end
	end

	return top, base
end

-- =========================
-- Manager state
-- =========================

local WorldButtonManager = {}
WorldButtonManager.Pressed = newSignal()
WorldButtonManager.Released = newSignal()
WorldButtonManager.Activated = newSignal()

local _started = false

local _buttons = {}          -- [Model] = state
local _pending = {}          -- [Model] = true
local _desiredEnabled = {}   -- [Model] = boolean
local _streamingRetryScheduled = setmetatable({}, { __mode = "k" }) -- [Model] = true
local _missingPartWarned = setmetatable({}, { __mode = "k" }) -- [Model] = true

local _roots = {}            -- [Instance] = {Conns={...}}

local _hovered = nil         -- state
local _activeClick = nil     -- state
local _character = nil       -- Model

local _defaultAnimType = "BASIC"  -- "BASIC"|"TACTILE"|"SQUISHY"|"JELLY"
local _defaultHoldable = true
local _defaultCooldown = 0.5
local _defaultNoHoldPressDuration = DEFAULT_NOHOLD_PRESS_DURATION
local _clickDistance = DEFAULT_CLICK_DISTANCE
local _defaultPressColorMode = "DARKEN" -- "DARKEN"|"LIGHTEN"
local _defaultHighlightMode = "ALL" -- "ALL"|"TOP"

local _renderConn = nil
local _renderActive = {} -- [state] = true

local _nextAttentionId = 0
local _serverBridgeConn = nil
local _serverAttentionIds = {} -- [Model] = {[serverAttentionId] = localAttentionId}
local _nextButtonWatchId = 0
local _buttonActivationWatches = setmetatable({}, { __mode = "k" }) -- [Model] = {[watchId] = {Callback=function, When="PRESS"|"RELEASE"|"BOTH"}}

local function normalizeWatchWhen(value)
	if value == "RELEASE" then
		return "RELEASE"
	end
	if value == "BOTH" or value == "ALL" then
		return "BOTH"
	end
	return "PRESS"
end

local function fireButtonActivationWatches(model, source, activationType, when)
	local modelWatches = _buttonActivationWatches[model]
	if not modelWatches then return end

	local phase = normalizeWatchWhen(when)
	for _, watch in pairs(modelWatches) do
		if watch.When == "BOTH" or watch.When == phase then
			task.spawn(watch.Callback, model, source, activationType, phase)
		end
	end
end

local function fireButtonActivated(model, source, activationType, when, fireSignal)
	if fireSignal ~= false then
		WorldButtonManager.Activated:Fire(model, source, activationType)
	end
	fireButtonActivationWatches(model, source, activationType, when)
end

-- =========================
-- Per-button decisions (live)
-- =========================

local function chooseAnimType(model)
	if CollectionService:HasTag(model, TAG_ANIM_BASIC) then
		return "BASIC"
	end
	if CollectionService:HasTag(model, TAG_ANIM_JELLY) then
		return "JELLY"
	end
	if CollectionService:HasTag(model, TAG_ANIM_SQUISHY) then
		return "SQUISHY"
	end
	if CollectionService:HasTag(model, TAG_ANIM_TACTILE) then
		return "TACTILE"
	end
	return _defaultAnimType
end

local function chooseHoldable(model)
	if CollectionService:HasTag(model, TAG_HOLD) then
		return true
	end
	if CollectionService:HasTag(model, TAG_NOHOLD) then
		return false
	end
	return _defaultHoldable
end

local function chooseCooldown(model)
	if CollectionService:HasTag(model, TAG_CUSTOMCOOLDOWN) then
		local v = model:GetAttribute(ATTR_CUSTOMCOOLDOWN)
		if typeof(v) == "number" and v > 0 then
			return v
		end
	end
	return _defaultCooldown
end

local function chooseNoHoldPressDuration(model)
	if CollectionService:HasTag(model, TAG_CUSTOMHELDTIME) then
		local v = model:GetAttribute(ATTR_CUSTOMHELDTIME)
		if typeof(v) == "number" then
			return math.clamp(v, 0, 0.5)
		end
	end
	return _defaultNoHoldPressDuration
end

local function choosePressColorMode(model)
	if CollectionService:HasTag(model, TAG_GLOW) then
		return "GLOW"
	end
	if CollectionService:HasTag(model, TAG_DARKEN) then
		return "DARKEN"
	end
	if CollectionService:HasTag(model, TAG_LIGHTEN) or CollectionService:HasTag(model, TAG_LIGHTEN_LEGACY) then
		return "LIGHTEN"
	end
	return _defaultPressColorMode
end

local function chooseHighlightMode(model)
	if CollectionService:HasTag(model, TAG_HIGHLIGHT_TOP) then
		return "TOP"
	end
	if CollectionService:HasTag(model, TAG_HIGHLIGHT_ALL) then
		return "ALL"
	end
	return _defaultHighlightMode
end

local function isClickable(model)
	return not CollectionService:HasTag(model, TAG_NOCLICK)
end

local function isSteppable(model)
	return not CollectionService:HasTag(model, TAG_NOSTEP)
end

-- =========================
-- Optional server bridge
-- =========================

local function isServerAttentionKey(v)
	local t = typeof(v)
	return t == "string" or t == "number"
end

local function resolvePayloadTargets(payload)
	local out = {}
	local seen = {}

	local function addModel(model)
		if not (model and model:IsA("Model")) then return end
		if seen[model] then return end
		seen[model] = true
		table.insert(out, model)
	end

	local raw = payload.targets or payload.models or payload.target or payload.model
	if raw == nil then
		return out
	end

	if typeof(raw) == "Instance" then
		addModel(raw)
	elseif typeof(raw) == "table" then
		for _, v in ipairs(raw) do
			if typeof(v) == "Instance" then
				addModel(v)
			end
		end
	elseif typeof(raw) == "string" then
		local keyword = string.upper(raw)
		if keyword == "ALL" then
			for model in pairs(_buttons) do
				addModel(model)
			end
		end
	end

	return out
end

local function clearServerAttentionIdsForModel(model)
	_serverAttentionIds[model] = nil
end

local function setServerAttentionId(model, serverAttentionId, localAttentionId)
	if not isServerAttentionKey(serverAttentionId) then return end
	if typeof(localAttentionId) ~= "number" or localAttentionId < 0 then return end

	local perModel = _serverAttentionIds[model]
	if not perModel then
		perModel = {}
		_serverAttentionIds[model] = perModel
	end
	perModel[serverAttentionId] = localAttentionId
end

local function getServerAttentionId(model, serverAttentionId)
	local perModel = _serverAttentionIds[model]
	if not perModel then return nil end
	return perModel[serverAttentionId]
end

local function clearServerAttentionId(model, serverAttentionId)
	local perModel = _serverAttentionIds[model]
	if not perModel then return end
	perModel[serverAttentionId] = nil
	if next(perModel) == nil then
		_serverAttentionIds[model] = nil
	end
end

local function clearServerAttentionIdsByLocalId(model, localAttentionId)
	local perModel = _serverAttentionIds[model]
	if not perModel then return end

	for serverAttentionId, mappedLocalId in pairs(perModel) do
		if mappedLocalId == localAttentionId then
			perModel[serverAttentionId] = nil
		end
	end

	if next(perModel) == nil then
		_serverAttentionIds[model] = nil
	end
end

local function startAttentionFromServer(model, kind, opts, serverAttentionId)
	local localAttentionId = -1
	if kind == "PULSE" then
		localAttentionId = WorldButtonManager.Pulse(model, opts)
	elseif kind == "VIBRATE" then
		localAttentionId = WorldButtonManager.Vibrate(model, opts)
	elseif kind == "SHINE" then
		localAttentionId = WorldButtonManager.Shine(model, opts)
	end

	if not isServerAttentionKey(serverAttentionId) then return end
	local existingId = getServerAttentionId(model, serverAttentionId)
	if typeof(existingId) == "number" then
		WorldButtonManager.StopAttention(model, existingId)
	end
	setServerAttentionId(model, serverAttentionId, localAttentionId)
end

local function stopAttentionFromServer(model, payload)
	local serverAttentionId = payload.serverAttentionId
	if isServerAttentionKey(serverAttentionId) then
		local localAttentionId = getServerAttentionId(model, serverAttentionId)
		if typeof(localAttentionId) == "number" then
			WorldButtonManager.StopAttention(model, localAttentionId)
		end
		clearServerAttentionId(model, serverAttentionId)
		return
	end

	local localAttentionId = payload.attentionId
	if typeof(localAttentionId) == "number" then
		WorldButtonManager.StopAttention(model, localAttentionId)
		return
	end

	WorldButtonManager.StopAllAttention(model)
	clearServerAttentionIdsForModel(model)
end

local function handleServerBridgePayload(payload)
	if typeof(payload) ~= "table" then return end
	local actionRaw = payload.action or payload.cmd or payload.type
	if typeof(actionRaw) ~= "string" then return end
	local action = string.upper(actionRaw)

	local targets = resolvePayloadTargets(payload)
	if #targets == 0 then return end

	if action == "LOCK" or action == "DISABLE" then
		for _, model in ipairs(targets) do
			WorldButtonManager.SetEnabled(model, false)
		end
		return
	end

	if action == "UNLOCK" or action == "ENABLE" then
		for _, model in ipairs(targets) do
			WorldButtonManager.SetEnabled(model, true)
		end
		return
	end

	if action == "SET_LOCKED" then
		if typeof(payload.locked) ~= "boolean" then return end
		for _, model in ipairs(targets) do
			WorldButtonManager.SetEnabled(model, not payload.locked)
		end
		return
	end

	if action == "SET_ENABLED" then
		if typeof(payload.enabled) ~= "boolean" then return end
		for _, model in ipairs(targets) do
			WorldButtonManager.SetEnabled(model, payload.enabled)
		end
		return
	end

	local attentionKind = nil
	if action == "ATTENTION" then
		if typeof(payload.kind) == "string" then
			attentionKind = string.upper(payload.kind)
		end
	elseif action == "PULSE" or action == "VIBRATE" or action == "SHINE" then
		attentionKind = action
	end

	if attentionKind == "PULSE" or attentionKind == "VIBRATE" or attentionKind == "SHINE" then
		for _, model in ipairs(targets) do
			startAttentionFromServer(model, attentionKind, payload.opts, payload.serverAttentionId)
		end
		return
	end

	if action == "STOP_ATTENTION" then
		for _, model in ipairs(targets) do
			stopAttentionFromServer(model, payload)
		end
		return
	end

	if action == "STOP_ALL_ATTENTION" then
		for _, model in ipairs(targets) do
			WorldButtonManager.StopAllAttention(model)
			clearServerAttentionIdsForModel(model)
		end
	end
end

local function findServerBridgeRemote(config)
	if config and typeof(config.ServerBridgeRemote) == "Instance" then
		local remote = config.ServerBridgeRemote
		if remote:IsA("RemoteEvent") then
			return remote
		end
	end

	local RemoteNames = {
		DEFAULT_SERVER_BRIDGE_REMOTE_NAME,
		LEGACY_SERVER_BRIDGE_REMOTE_NAME,
		OLDER_LEGACY_SERVER_BRIDGE_REMOTE_NAME,
	}
	if config and typeof(config.ServerBridgeRemoteName) == "string" and config.ServerBridgeRemoteName ~= "" then
		RemoteNames = { config.ServerBridgeRemoteName }
	end

	for _, RemoteName in ipairs(RemoteNames) do
		local found = ReplicatedStorage:FindFirstChild(RemoteName, true)
		if found and found:IsA("RemoteEvent") then
			return found
		end
	end
	return nil
end

local function bindServerBridge(config)
	if _serverBridgeConn then return end
	local remote = findServerBridgeRemote(config)
	if not remote then
		dprint("Server bridge remote not found; skipping.")
		return
	end

	_serverBridgeConn = remote.OnClientEvent:Connect(handleServerBridgePayload)
	dprint("Server bridge connected:", remote:GetFullName())
end

-- =========================
-- Eligibility for tracking
-- =========================

local function isUnderAnyRoot(model)
	for rootInst in pairs(_roots) do
		if model:IsDescendantOf(rootInst) then
			return true
		end
	end
	return false
end

local function isEligibleToTrack(model)
	local byGlobal = CollectionService:HasTag(model, TAG_GLOBAL)
	local byLocal = CollectionService:HasTag(model, TAG_LOCAL) and isUnderAnyRoot(model)
	return byGlobal, byLocal
end

-- =========================
-- Highlight
-- =========================

local function applyHighlightBinding(state)
	local mode = chooseHighlightMode(state.Model)
	if mode == "TOP" then
		state.Highlight.Adornee = state.Top
		state.Highlight.Parent = state.Top
	else
		state.Highlight.Adornee = state.Model
		state.Highlight.Parent = state.Model
	end
end

local function createHighlight(state)
	if state.Highlight and state.Highlight.Parent then return end
	local h = Instance.new("Highlight")
	h.Name = "__DFB_SelectionHighlight_Local"
	h.DepthMode = HIGHLIGHT_DEPTH_MODE
	h.FillColor = HIGHLIGHT_FILL_COLOR
	h.FillTransparency = HIGHLIGHT_FILL_TRANSPARENCY
	h.OutlineColor = HIGHLIGHT_OUTLINE_COLOR
	h.OutlineTransparency = HIGHLIGHT_OUTLINE_TRANSPARENCY
	state.Highlight = h
	applyHighlightBinding(state)
end

local function destroyHighlight(state)
	if state.Highlight then
		state.Highlight:Destroy()
	end
	state.Highlight = nil
end

-- =========================
-- Value base (so attention can stack while tweens run)
-- =========================

local function ensureValues(state)
	if state.ValueFolder and state.ValueFolder.Parent then return end

	local folder = Instance.new("Folder")
	folder.Name = "__DFB_LocalValues"
	folder.Parent = state.Top

	local sv = Instance.new("Vector3Value")
	sv.Name = "Size"
	sv.Value = state.Top.Size
	sv.Parent = folder

	local cfv = Instance.new("CFrameValue")
	cfv.Name = "CFrame"
	cfv.Value = state.Top.CFrame
	cfv.Parent = folder

	local colv = Instance.new("Color3Value")
	colv.Name = "Color"
	colv.Value = state.Top.Color
	colv.Parent = folder

	local baseSizeValue = nil
	local baseCFrameValue = nil
	if state.Base and state.Base.Parent and state.Base ~= state.Top then
		baseSizeValue = Instance.new("Vector3Value")
		baseSizeValue.Name = "BaseSize"
		baseSizeValue.Value = state.Base.Size
		baseSizeValue.Parent = folder

		baseCFrameValue = Instance.new("CFrameValue")
		baseCFrameValue.Name = "BaseCFrame"
		baseCFrameValue.Value = state.Base.CFrame
		baseCFrameValue.Parent = folder
	end

	state.ValueFolder = folder
	state.SizeValue = sv
	state.CFrameValue = cfv
	state.ColorValue = colv
	state.BaseSizeValue = baseSizeValue
	state.BaseCFrameValue = baseCFrameValue
end

local function cancelTweens(state, bumpToken)
	if state.TransformTween then state.TransformTween:Cancel(); state.TransformTween = nil end
	if state.CFrameTween then state.CFrameTween:Cancel(); state.CFrameTween = nil end
	if state.BaseTransformTween then state.BaseTransformTween:Cancel(); state.BaseTransformTween = nil end
	if state.BaseCFrameTween then state.BaseCFrameTween:Cancel(); state.BaseCFrameTween = nil end
	if state.ColorTween then state.ColorTween:Cancel(); state.ColorTween = nil end
	if bumpToken ~= false then
		state.ReleaseChainToken += 1
	end
end

local function sampleAttentionContribution(handle, loopsDone)
	local topPulse = 0
	local basePulse = 0
	local shineBlend = 0
	local vibPos = Vector3.zero
	local vibRot = Vector3.zero

	local phase = loopsDone * math.pi * 2
	if handle.kind == "PULSE" then
		local waveMain = math.sin(phase)
		local waveJelly = math.sin(phase * ATTENTION_PULSE_JELLY_FREQ + handle.seed * 0.003 + 0.7) * ATTENTION_PULSE_JELLY_WEIGHT
		local pulseWave = (waveMain * 0.82) + waveJelly
		if pulseWave > 0 then
			pulseWave *= 1.2
		else
			pulseWave *= 0.55
		end

		topPulse = ATTENTION_PULSE_SCALE * pulseWave
		basePulse = ATTENTION_PULSE_SCALE * ATTENTION_BASE_PULSE_RATIO * pulseWave
	elseif handle.kind == "SHINE" then
		shineBlend = ATTENTION_SHINE_V_ADD * ((math.sin(phase) + 1) * 0.5)
	elseif handle.kind == "VIBRATE" then
		local sx = math.sin(phase * 6.8 + handle.seed * 0.01)
		local sz = math.sin(phase * 7.5 + handle.seed * 0.013 + 1.1)
		vibPos = Vector3.new(sx, 0, sz) * ATTENTION_VIBRATE_POS

		local rx = math.sin(phase * 8.4 + handle.seed * 0.021) * ATTENTION_VIBRATE_ROT
		local rz = math.sin(phase * 7.9 + handle.seed * 0.018 + 1.9) * ATTENTION_VIBRATE_ROT
		vibRot = Vector3.new(rx, 0, rz)
	end

	return topPulse, basePulse, shineBlend, vibPos, vibRot
end

local function beginAttentionHandleStop(handle, now)
	if handle.stopStartTime then return end

	local loopsDone = (now - handle.startTime) * handle.speed
	if handle.loops >= 0 and loopsDone > handle.loops then
		loopsDone = handle.loops
	end

	local topPulse, basePulse, shineBlend, vibPos, vibRot = sampleAttentionContribution(handle, loopsDone)

	handle.stopStartTime = now
	handle.stopDuration = ATTENTION_STOP_SMOOTH_TIME
	handle.stopTopPulse = topPulse
	handle.stopBasePulse = basePulse
	handle.stopShineBlend = shineBlend
	handle.stopVibPos = vibPos
	handle.stopVibRot = vibRot
end

local function markRenderActive(state, active)
	if active then
		_renderActive[state] = true
		if not _renderConn then
			_renderConn = RunService.RenderStepped:Connect(function()
				local now = os.clock()

				for st in pairs(_renderActive) do
					if not st.Model.Parent then
						_renderActive[st] = nil
						continue
					end

					local topBaseSize = (st.SizeValue and st.SizeValue.Value) or st.Top.Size
					local topBaseCF = (st.CFrameValue and st.CFrameValue.Value) or st.Top.CFrame
					local topBaseColor = (st.ColorValue and st.ColorValue.Value) or st.Top.Color

					local topPulseAdd = 0
					local basePulseAdd = 0
					local shineWhiteBlend = 0
					local vibPos = Vector3.zero
					local vibRot = Vector3.zero

					if st.Enabled then
						for id, handle in pairs(st.Attention) do
							if handle.stopStartTime then
								local duration = math.max(handle.stopDuration or ATTENTION_STOP_SMOOTH_TIME, 0.0001)
								local elapsed = now - handle.stopStartTime
								if elapsed >= duration then
									st.Attention[id] = nil
									st.AttentionByKind[handle.kind][id] = nil
									clearServerAttentionIdsByLocalId(st.Model, id)
								else
									local alpha = elapsed / duration
									local fade = 1 - math.clamp(alpha, 0, 1)
									local easedFade = fade * fade * (3 - 2 * fade)
									topPulseAdd += (handle.stopTopPulse or 0) * easedFade
									basePulseAdd += (handle.stopBasePulse or 0) * easedFade
									shineWhiteBlend += (handle.stopShineBlend or 0) * easedFade
									vibPos += (handle.stopVibPos or Vector3.zero) * easedFade
									vibRot += (handle.stopVibRot or Vector3.zero) * easedFade
								end
							else
								local t = now - handle.startTime
								local loopsDone = t * handle.speed
								local finished = (not handle.untilStop) and handle.loops >= 0 and loopsDone >= handle.loops

								if finished then
									beginAttentionHandleStop(handle, now)
									topPulseAdd += handle.stopTopPulse or 0
									basePulseAdd += handle.stopBasePulse or 0
									shineWhiteBlend += handle.stopShineBlend or 0
									vibPos += handle.stopVibPos or Vector3.zero
									vibRot += handle.stopVibRot or Vector3.zero
								else
									local topPulse, basePulse, shineBlend, vibPosAdd, vibRotAdd = sampleAttentionContribution(handle, loopsDone)
									topPulseAdd += topPulse
									basePulseAdd += basePulse
									shineWhiteBlend += shineBlend
									vibPos += vibPosAdd
									vibRot += vibRotAdd
								end
							end
						end
					else
						table.clear(st.Attention)
						for k in pairs(st.AttentionByKind) do
							table.clear(st.AttentionByKind[k])
						end
					end

					local topPulse = math.clamp(topPulseAdd, -0.12, 0.20)
					local topScaleXZ = 1 + topPulse
					local topScaleY = 1 + math.clamp(topPulse * ATTENTION_PULSE_Y_STRETCH, -0.04, 0.06)
					local finalSize = Vector3.new(topBaseSize.X * topScaleXZ, topBaseSize.Y * topScaleY, topBaseSize.Z * topScaleXZ)

					local deltaY = topBaseSize.Y - finalSize.Y
					local cf = topBaseCF * CFrame.new(0, -deltaY / 2, 0)
					cf = cf * CFrame.new(vibPos) * CFrame.Angles(vibRot.X, vibRot.Y, vibRot.Z)

					local shineBlend = math.clamp(shineWhiteBlend, 0, 0.65)
					local finalColor = blendColorTowardWhite(topBaseColor, shineBlend)

					st.Top.Size = finalSize
					st.Top.CFrame = cf
					st.Top.Color = finalColor

					if st.Base and st.Base.Parent and st.Base ~= st.Top then
						local baseRestSize = (st.BaseSizeValue and st.BaseSizeValue.Value) or st.OrigBaseSize or st.Base.Size
						local baseRestCF = (st.BaseCFrameValue and st.BaseCFrameValue.Value) or st.OrigBaseCFrame or st.Base.CFrame
						local basePulse = math.clamp(basePulseAdd, -0.06, 0.10)
						local baseScaleXZ = 1 + basePulse
						local baseScaleY = 1 + math.clamp(basePulse * ATTENTION_PULSE_Y_STRETCH * 0.8, -0.02, 0.03)
						local baseFinalSize = Vector3.new(
							baseRestSize.X * baseScaleXZ,
							baseRestSize.Y * baseScaleY,
							baseRestSize.Z * baseScaleXZ
						)

						local baseDeltaY = baseRestSize.Y - baseFinalSize.Y
						local baseCF2 = baseRestCF * CFrame.new(0, -baseDeltaY / 2, 0)
						st.Base.Size = baseFinalSize
						st.Base.CFrame = baseCF2
					end

					local hasAttention = next(st.Attention) ~= nil
					local hasTweens = (st.TransformTween ~= nil) or (st.CFrameTween ~= nil) or (st.BaseTransformTween ~= nil) or (st.BaseCFrameTween ~= nil) or (st.ColorTween ~= nil)
					if not hasAttention and not hasTweens then
						_renderActive[st] = nil
					end
				end

				if _renderConn and next(_renderActive) == nil then
					_renderConn:Disconnect()
					_renderConn = nil
				end
			end)
		end
	else
		_renderActive[state] = nil
		if _renderConn and next(_renderActive) == nil then
			_renderConn:Disconnect()
			_renderConn = nil
		end
	end
end

local function stopAttentionHandleSmooth(state, attentionId)
	local handle = state.Attention[attentionId]
	if not handle then return false end
	beginAttentionHandleStop(handle, os.clock())
	markRenderActive(state, true)
	return true
end

local function stopAllAttentionHandlesSmooth(state)
	local now = os.clock()
	local any = false
	for _, handle in pairs(state.Attention) do
		beginAttentionHandleStop(handle, now)
		any = true
	end
	if any then
		markRenderActive(state, true)
	end
	return any
end

local function setInstantBase(state, size, cf, color, baseSize, baseCF)
	ensureValues(state)
	cancelTweens(state)

	state.SizeValue.Value = size
	state.CFrameValue.Value = cf
	state.ColorValue.Value = color

	state.Top.Size = size
	state.Top.CFrame = cf
	state.Top.Color = color

	if state.Base and state.Base.Parent and state.Base ~= state.Top and baseSize and baseCF then
		if state.BaseSizeValue then
			state.BaseSizeValue.Value = baseSize
		end
		if state.BaseCFrameValue then
			state.BaseCFrameValue.Value = baseCF
		end
		state.Base.Size = baseSize
		state.Base.CFrame = baseCF
	end
end

local function tweenBase(state, tInfoTransform, tInfoColor, size, cf, color, baseSize, baseCF, preserveToken)
	ensureValues(state)
	if preserveToken then
		cancelTweens(state, false)
	else
		cancelTweens(state)
	end

	local sv = state.SizeValue
	local cfv = state.CFrameValue
	local colv = state.ColorValue

	state.TransformTween = TweenService:Create(sv, tInfoTransform, { Value = size })
	state.CFrameTween = TweenService:Create(cfv, tInfoTransform, { Value = cf })
	state.ColorTween = TweenService:Create(colv, tInfoColor, { Value = color })
	if state.BaseSizeValue and baseSize then
		state.BaseTransformTween = TweenService:Create(state.BaseSizeValue, tInfoTransform, { Value = baseSize })
	end
	if state.BaseCFrameValue and baseCF then
		state.BaseCFrameTween = TweenService:Create(state.BaseCFrameValue, tInfoTransform, { Value = baseCF })
	end

	state.TransformTween:Play()
	state.CFrameTween:Play()
	state.ColorTween:Play()
	if state.BaseTransformTween then
		state.BaseTransformTween:Play()
	end
	if state.BaseCFrameTween then
		state.BaseCFrameTween:Play()
	end

	markRenderActive(state, true)

	local tokenAtStart = state.ReleaseChainToken
	local transformTween = state.TransformTween
	local cframeTween = state.CFrameTween
	local colorTween = state.ColorTween
	local baseTransformTween = state.BaseTransformTween
	local baseCFrameTween = state.BaseCFrameTween
	task.spawn(function()
		transformTween.Completed:Wait()
		if state.ReleaseChainToken ~= tokenAtStart then return end
		if state.TransformTween == transformTween then
			state.TransformTween = nil
		end
		if state.CFrameTween == cframeTween then
			state.CFrameTween = nil
		end
		if state.BaseTransformTween == baseTransformTween then
			state.BaseTransformTween = nil
		end
		if state.BaseCFrameTween == baseCFrameTween then
			state.BaseCFrameTween = nil
		end
		if state.ColorTween == colorTween then
			state.ColorTween = nil
		end
		markRenderActive(state, true)
	end)
end

local function tweenBaseChain(state, steps)
	ensureValues(state)
	cancelTweens(state)
	local token = state.ReleaseChainToken
	markRenderActive(state, true)

	task.spawn(function()
		for _, step in ipairs(steps) do
			if state.ReleaseChainToken ~= token then return end
			tweenBase(state, step.tInfoT, step.tInfoC, step.size, step.cf, step.color, step.baseSize, step.baseCF, true)
			local dur = math.max(step.tInfoT.Time, step.tInfoC.Time)
			local t0 = os.clock()
			while os.clock() - t0 < dur do
				if state.ReleaseChainToken ~= token then return end
				task.wait(0.016)
			end
		end
		if state.ReleaseChainToken ~= token then return end
		state.TransformTween = nil
		state.CFrameTween = nil
		state.BaseTransformTween = nil
		state.BaseCFrameTween = nil
		state.ColorTween = nil
		markRenderActive(state, true)
	end)
end

local function applyPressMaterial(state, pressed)
	local mode = choosePressColorMode(state.Model)
	local targetMaterial = state.OrigMaterial
	if pressed and mode == "GLOW" and state.Enabled then
		targetMaterial = Enum.Material.Neon
	end
	state.Top.Material = targetMaterial
end

local function getPressTargets(state, animType)
	local pressMode = choosePressColorMode(state.Model)
	local dcol = computeDisabledColor(state.OrigColor)
	local baseOrigSize = state.OrigBaseSize
	local baseOrigCF = state.OrigBaseCFrame

	if animType == "BASIC" then
		local ps, pc = computeBasicPressedTransform(state.OrigSize, state.OrigCFrame)
		local pcol = computeBasicPressedColor(state.OrigColor, pressMode)
		return ps, pc, pcol, dcol, baseOrigSize, baseOrigCF
	elseif animType == "TACTILE" then
		local ps, pc = computeTactilePressedTransform(state.OrigSize, state.OrigCFrame)
		local pcol = computeTactilePressedColor(state.OrigColor, pressMode)
		return ps, pc, pcol, dcol, baseOrigSize, baseOrigCF
	elseif animType == "SQUISHY" then
		local ps, pc = computeSquishyPressedTopTransform(state.OrigSize, state.OrigCFrame)
		local pcol = computeSquishyPressedColor(state.OrigColor, pressMode)
		local pbs, pbc = baseOrigSize, baseOrigCF
		if baseOrigSize and baseOrigCF then
			pbs, pbc = computeSquishyPressedBaseTransform(baseOrigSize, baseOrigCF)
			pc = applyBaseSquishOffsetToTopCF(pc, baseOrigSize, pbs)
		end
		return ps, pc, pcol, dcol, pbs, pbc
	else -- JELLY
		local ps, pc = computeJellyPressedTopTransform(state.OrigSize, state.OrigCFrame)
		local pcol = computeJellyPressedColor(state.OrigColor, pressMode)
		local pbs, pbc = baseOrigSize, baseOrigCF
		if baseOrigSize and baseOrigCF then
			pbs, pbc = computeJellyPressedBaseTransform(baseOrigSize, baseOrigCF)
			pc = applyBaseSquishOffsetToTopCF(pc, baseOrigSize, pbs)
		end
		return ps, pc, pcol, dcol, pbs, pbc
	end
end

local function shouldStopAttentionOnPress(source, suppressSignal)
	if suppressSignal then
		return false
	end
	return source == "CLICK" or source == "STEP" or source == "HOLD" or source == "AUTO"
end

local function playPress(state, source, suppressSignal)
	if not state.Enabled then return state.PressGeneration end

	state.PressGeneration += 1
	local pressGeneration = state.PressGeneration

	local animType = chooseAnimType(state.Model)
	local ps, pc, pcol, _, pbs, pbc = getPressTargets(state, animType)

	if not suppressSignal then
		WorldButtonManager.Pressed:Fire(state.Model, source)
	end

	if shouldStopAttentionOnPress(source, suppressSignal) then
		-- stop any attention handles that are untilPressed (this button only)
		local now = os.clock()
		local queued = false
		for id, h in pairs(state.Attention) do
			if h.untilPressed then
				beginAttentionHandleStop(h, now)
				queued = true
			end
		end
		if queued then
			markRenderActive(state, true)
		end
	end

	applyPressMaterial(state, true)

	if animType == "BASIC" then
		tweenBase(state, TWEEN_BASIC_TRANSFORM, TWEEN_BASIC_COLOR, ps, pc, pcol, pbs, pbc)
	elseif animType == "JELLY" then
		tweenBase(state, TWEEN_JELLY_PRESS_TRANSFORM, TWEEN_JELLY_PRESS_COLOR, ps, pc, pcol, pbs, pbc)
	else
		local tT = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		local tC = TweenInfo.new(0.20, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		tweenBase(state, tT, tC, ps, pc, pcol, pbs, pbc)
	end

	return pressGeneration
end

local function playRelease(state, source, suppressSignal, expectedPressGeneration)
	if not state.Enabled then return end
	if expectedPressGeneration and state.PressGeneration ~= expectedPressGeneration then return end
	local animType = chooseAnimType(state.Model)

	if not suppressSignal then
		WorldButtonManager.Released:Fire(state.Model, source)
	end
	applyPressMaterial(state, false)

	if animType == "BASIC" then
		tweenBase(state, TWEEN_BASIC_TRANSFORM, TWEEN_BASIC_COLOR, state.OrigSize, state.OrigCFrame, state.OrigColor, state.OrigBaseSize, state.OrigBaseCFrame)
	elseif animType == "TACTILE" then
		local step1Size = Vector3.new(state.OrigSize.X * 0.995, state.OrigSize.Y * 1.08, state.OrigSize.Z * 0.995)
		local step1CF = anchoredCFrameFromSize(state.OrigSize, state.OrigCFrame, step1Size)

		local steps = {
			{
				tInfoT = TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				tInfoC = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				size = step1Size,
				cf = step1CF,
				color = state.OrigColor,
				baseSize = state.OrigBaseSize,
				baseCF = state.OrigBaseCFrame,
			},
			{
				tInfoT = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				tInfoC = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				size = state.OrigSize,
				cf = state.OrigCFrame,
				color = state.OrigColor,
				baseSize = state.OrigBaseSize,
				baseCF = state.OrigBaseCFrame,
			},
		}

		tweenBaseChain(state, steps)
	elseif animType == "SQUISHY" then
		local step1Size = Vector3.new(state.OrigSize.X * 0.992, state.OrigSize.Y * 1.10, state.OrigSize.Z * 0.992)
		local step1CF = anchoredCFrameFromSize(state.OrigSize, state.OrigCFrame, step1Size)
		local step1BaseSize = nil
		local step1BaseCF = nil
		if state.OrigBaseSize and state.OrigBaseCFrame then
			step1BaseSize = Vector3.new(state.OrigBaseSize.X * 0.97, state.OrigBaseSize.Y * 1.03, state.OrigBaseSize.Z * 0.97)
			step1BaseCF = anchoredCFrameFromSize(state.OrigBaseSize, state.OrigBaseCFrame, step1BaseSize)
			step1CF = applyBaseSquishOffsetToTopCF(step1CF, state.OrigBaseSize, step1BaseSize)
		end

		local steps = {
			{
				tInfoT = TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				tInfoC = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				size = step1Size,
				cf = step1CF,
				color = state.OrigColor,
				baseSize = step1BaseSize,
				baseCF = step1BaseCF,
			},
			{
				tInfoT = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				tInfoC = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				size = state.OrigSize,
				cf = state.OrigCFrame,
				color = state.OrigColor,
				baseSize = state.OrigBaseSize,
				baseCF = state.OrigBaseCFrame,
			},
		}

		tweenBaseChain(state, steps)
	else -- JELLY
		tweenBase(
			state,
			TWEEN_JELLY_RELEASE_TRANSFORM,
			TWEEN_JELLY_RELEASE_COLOR,
			state.OrigSize,
			state.OrigCFrame,
			state.OrigColor,
			state.OrigBaseSize,
			state.OrigBaseCFrame
		)
	end
end

local function playDisabledVisual(state, animate)
	local animType = chooseAnimType(state.Model)
	local ps, pc, _, dcol, pbs, pbc = getPressTargets(state, animType)
	applyPressMaterial(state, false)
	if animate then
		tweenBase(state, TWEEN_BASIC_TRANSFORM, TWEEN_BASIC_COLOR, ps, pc, dcol, pbs, pbc)
	else
		setInstantBase(state, ps, pc, dcol, pbs, pbc)
	end
end

local function playEnabledVisual(state, animate)
	applyPressMaterial(state, false)
	if animate then
		tweenBase(state, TWEEN_BASIC_TRANSFORM, TWEEN_BASIC_COLOR, state.OrigSize, state.OrigCFrame, state.OrigColor, state.OrigBaseSize, state.OrigBaseCFrame)
	else
		setInstantBase(state, state.OrigSize, state.OrigCFrame, state.OrigColor, state.OrigBaseSize, state.OrigBaseCFrame)
	end
end

-- =========================
-- NOHOLD loop
-- =========================

local function shouldNoHoldActive(state)
	if not state.Enabled then return false end
	if chooseHoldable(state.Model) then return false end

	local clickHeldOk = state.ClickHeld and isClickable(state.Model)
	local stepHeldOk = state.StepHeld and isSteppable(state.Model)
	return clickHeldOk or stepHeldOk
end

local function getNoHoldActivationType(state)
	local stepHeldOk = state.StepHeld and isSteppable(state.Model)
	local clickHeldOk = state.ClickHeld and isClickable(state.Model)

	if stepHeldOk then
		return "STEP"
	end
	if clickHeldOk then
		return "CLICK"
	end
	return "AUTO"
end

local function startNoHoldLoop(state)
	if state.NoHoldThread then return end

	state.NoHoldThread = task.spawn(function()
		while shouldNoHoldActive(state) do
			local activationType = getNoHoldActivationType(state)
			fireButtonActivated(state.Model, "AUTO", activationType, "PRESS")
			local pressGeneration = playPress(state, "AUTO")

			task.wait(chooseNoHoldPressDuration(state.Model))

			playRelease(state, "AUTO", false, pressGeneration)
			fireButtonActivated(state.Model, "AUTO", activationType, "RELEASE", false)

			local cd = chooseCooldown(state.Model)
			local t0 = os.clock()
			while os.clock() - t0 < cd do
				if not shouldNoHoldActive(state) then
					break
				end
				task.wait(0.03)
			end
		end

		state.NoHoldThread = nil
		if state.Enabled then
			playRelease(state, "AUTO")
		end
	end)
end

local function updateHoldVisual(state, suppressSignal)
	if not state.Enabled then return end
	local down = state.PressedByClick or state.PressedByStep
	if down then
		playPress(state, "HOLD", suppressSignal)
	else
		playRelease(state, "HOLD", suppressSignal)
	end
end

-- =========================
-- Click detector + step wiring (click detector follows DFB_NOCLICK live)
-- =========================

local function getClickDetectorParent(state)
	local parent = state.ClickDetectorHomeParent
	if parent and parent.Parent and (parent == state.Model or parent:IsDescendantOf(state.Model)) then
		return parent
	end
	return state.Top
end

local function ensureClickDetector(state)
	if state.ClickDetector and state.ClickDetector.Parent then
		if state.CreatedClickDetector then
			state.ClickDetector.MaxActivationDistance = _clickDistance
		end
		return state.ClickDetector
	end

	if state.ClickDetector and not state.ClickDetector.Parent then
		state.ClickDetector.Parent = getClickDetectorParent(state)
		if state.CreatedClickDetector then
			state.ClickDetector.MaxActivationDistance = _clickDistance
		end
		return state.ClickDetector
	end

	local cd = state.Top:FindFirstChildOfClass("ClickDetector")
	if cd then
		state.ClickDetector = cd
		state.CreatedClickDetector = false
		state.ClickDetectorHomeParent = cd.Parent
		return cd
	end

	cd = Instance.new("ClickDetector")
	cd.MaxActivationDistance = _clickDistance
	cd.Parent = state.Top
	state.ClickDetector = cd
	state.CreatedClickDetector = true
	state.ClickDetectorHomeParent = state.Top
	return cd
end

local function clearClickInputState(state)
	if _hovered == state then _hovered = nil end
	if _activeClick == state then _activeClick = nil end
	destroyHighlight(state)

	local hadPressedByClick = state.PressedByClick
	local hadClickHeld = state.ClickHeld
	state.PressedByClick = false
	state.ClickHeld = false

	if not state.Enabled then return end
	if chooseHoldable(state.Model) then
		if hadPressedByClick then
			updateHoldVisual(state, true)
		end
	else
		if hadClickHeld and not state.StepHeld then
			playRelease(state, "MODE", true)
		end
	end
end

local function clearStepInputState(state)
	local hadPressedByStep = state.PressedByStep
	local hadStepHeld = state.StepHeld

	state.PressedByStep = false
	state.StepHeld = false
	table.clear(state.TouchingParts)

	if not state.Enabled then return end
	if chooseHoldable(state.Model) then
		if hadPressedByStep then
			updateHoldVisual(state, true)
		end
	else
		if hadStepHeld and not state.ClickHeld then
			playRelease(state, "MODE", true)
		end
	end
end

local function bindClickDetector(state, clickDetector)
	disconnectAll(state.ClickConns)

	table.insert(state.ClickConns, clickDetector.MouseHoverEnter:Connect(function(plr)
		if plr ~= LocalPlayer then return end
		if not state.Enabled then return end
		if not isClickable(state.Model) then return end

		_hovered = state
		UiSfx.PlayHover()
		createHighlight(state)
	end))

	table.insert(state.ClickConns, clickDetector.MouseHoverLeave:Connect(function(plr)
		if plr ~= LocalPlayer then return end
		if _hovered == state then _hovered = nil end
		destroyHighlight(state)

		-- If NOHOLD repeating via click and user drags off while holding, stop repeating.
		if _activeClick == state and not chooseHoldable(state.Model) then
			state.ClickHeld = false
		end
	end))

	table.insert(state.ClickConns, clickDetector.MouseClick:Connect(function(plr)
		if plr ~= LocalPlayer then return end
		if not state.Enabled then return end
		if not isClickable(state.Model) then return end

		fireButtonActivated(state.Model, "CLICK", "CLICK", "RELEASE")
		local pressGeneration = playPress(state, "CLICK")
		local releaseDelay = chooseHoldable(state.Model) and DEFAULT_NOHOLD_PRESS_DURATION or chooseNoHoldPressDuration(state.Model)
		task.delay(releaseDelay, function()
			if state.Enabled then
				playRelease(state, "CLICK", false, pressGeneration)
			end
		end)
	end))
end

local function setClickDetectorEnabled(state, enabled)
	if enabled then
		local cd = ensureClickDetector(state)
		bindClickDetector(state, cd)
		return
	end

	disconnectAll(state.ClickConns)

	if not state.ClickDetector then
		local existing = state.Top:FindFirstChildOfClass("ClickDetector")
		if existing then
			state.ClickDetector = existing
			state.CreatedClickDetector = false
			state.ClickDetectorHomeParent = existing.Parent
		end
	end

	if state.ClickDetector then
		if state.CreatedClickDetector then
			state.ClickDetector:Destroy()
			state.ClickDetector = nil
			state.CreatedClickDetector = false
		else
			state.ClickDetector.Parent = nil
		end
	end
end

local function syncClickableState(state)
	if isClickable(state.Model) then
		setClickDetectorEnabled(state, true)
	else
		clearClickInputState(state)
		setClickDetectorEnabled(state, false)
	end
end

local function wireInteractions(state)
	syncClickableState(state)

	-- Step
	table.insert(state.Conns, state.Top.Touched:Connect(function(hit)
		if not state.Enabled then return end
		if not isSteppable(state.Model) then return end
		local char = _character
		if not char then return end
		if not hit:IsDescendantOf(char) then return end

		state.TouchingParts[hit] = true

		if chooseHoldable(state.Model) then
			if not state.PressedByStep then
				state.PressedByStep = true
				fireButtonActivated(state.Model, "STEP", "STEP", "PRESS")
				updateHoldVisual(state)
			end
		else
			state.StepHeld = true
			startNoHoldLoop(state)
		end
	end))

	table.insert(state.Conns, state.Top.TouchEnded:Connect(function(hit)
		local char = _character
		if char and not hit:IsDescendantOf(char) then
			state.TouchingParts[hit] = nil
			return
		end

		state.TouchingParts[hit] = nil

		local anyTouching = false
		for _ in pairs(state.TouchingParts) do
			anyTouching = true
			break
		end

		if chooseHoldable(state.Model) then
			if not anyTouching and state.PressedByStep then
				fireButtonActivationWatches(state.Model, "STEP", "STEP", "RELEASE")
				state.PressedByStep = false
				updateHoldVisual(state)
			end
		else
			if not anyTouching then
				state.StepHeld = false
			end
		end
	end))
end

-- =========================
-- Register / Cleanup
-- =========================

local function cleanupButton(model)
	local state = _buttons[model]
	_streamingRetryScheduled[model] = nil
	_missingPartWarned[model] = nil
	if not state then
		_pending[model] = nil
		return
	end

	if _hovered == state then _hovered = nil end
	if _activeClick == state then _activeClick = nil end

	cancelTweens(state)
	destroyHighlight(state)
	disconnectAll(state.ClickConns)
	disconnectAll(state.Conns)

	if state.ClickDetector then
		if state.CreatedClickDetector then
			state.ClickDetector:Destroy()
		elseif not state.ClickDetector.Parent then
			state.ClickDetector.Parent = getClickDetectorParent(state)
		end
	end

	if state.ValueFolder then
		state.ValueFolder:Destroy()
	end

	state.Top.Material = state.OrigMaterial
	if state.Base and state.Base.Parent and state.Base ~= state.Top and state.OrigBaseSize and state.OrigBaseCFrame then
		state.Base.Size = state.OrigBaseSize
		state.Base.CFrame = state.OrigBaseCFrame
	end

	_buttons[model] = nil
	clearServerAttentionIdsForModel(model)
	_pending[model] = nil
end

local function registerButton(model, top, base, trackedByGlobal, trackedByLocal)
	if _buttons[model] then return end

	local desired = _desiredEnabled[model]
	if desired == nil then desired = true end

	local state = {
		Model = model,
		Top = top,
		Base = base,

		OrigSize = top.Size,
		OrigCFrame = top.CFrame,
		OrigColor = top.Color,
		OrigMaterial = top.Material,
		OrigBaseSize = base and base.Size or nil,
		OrigBaseCFrame = base and base.CFrame or nil,

		Enabled = desired,

		PressedByClick = false,
		PressedByStep = false,

		ClickHeld = false,
		StepHeld = false,

		TouchingParts = {},

		ClickDetector = nil,
		CreatedClickDetector = false,
		ClickDetectorHomeParent = nil,
		ClickConns = {},

		Highlight = nil,

		ValueFolder = nil,
		SizeValue = nil,
		CFrameValue = nil,
		ColorValue = nil,
		BaseSizeValue = nil,
		BaseCFrameValue = nil,

		TransformTween = nil,
		CFrameTween = nil,
		BaseTransformTween = nil,
		BaseCFrameTween = nil,
		ColorTween = nil,
		ReleaseChainToken = 0,
		PressGeneration = 0,

		NoHoldThread = nil,

		Attention = {},
		AttentionByKind = {
			PULSE = {},
			VIBRATE = {},
			SHINE = {},
		},

		Conns = {},

		TrackedByGlobal = trackedByGlobal,
		TrackedByLocal = trackedByLocal,
	}

	_buttons[model] = state

	ensureValues(state)
	wireInteractions(state)

	-- apply enabled state instantly on register
	if desired then
		playEnabledVisual(state, false)
	else
		playDisabledVisual(state, false)
	end

	table.insert(state.Conns, model.AncestryChanged:Connect(function()
		if not model.Parent then
			cleanupButton(model)
			return
		end

		local byG, byL = isEligibleToTrack(model)
		state.TrackedByGlobal = byG
		state.TrackedByLocal = byL

		if not byG and not byL then
			cleanupButton(model)
		end
	end))
end

local function queueRegisterButton(inst)
	if not inst:IsA("Model") then return end
	local model = inst
	if _buttons[model] then return end
	if _pending[model] then return end

	local byG, byL = isEligibleToTrack(model)
	if not byG and not byL then return end

	_pending[model] = true

	task.spawn(function()
		local start = os.clock()
		local top = nil
		local base = nil

		while os.clock() - start < PART_RESOLVE_TIMEOUT do
			if not model.Parent then
				_pending[model] = nil
				return
			end

			top = findPartByName(model, "Top")
			if top then
				base = findPartByName(model, "Base")
				break
			end

			task.wait(PART_RESOLVE_STEP)
		end

		if not top then
			top, base = fallbackPickTopBase(model)
		end

		_pending[model] = nil

		if not model.Parent then return end
		if _buttons[model] then return end

		local okG, okL = isEligibleToTrack(model)
		if not okG and not okL then return end

		if not top then
			local descendantCount = #model:GetDescendants()
			if Workspace.StreamingEnabled and descendantCount == 0 then
				if not _streamingRetryScheduled[model] then
					_streamingRetryScheduled[model] = true
					task.delay(STREAMING_RETRY_DELAY, function()
						_streamingRetryScheduled[model] = nil
						if model.Parent and not _buttons[model] and not _pending[model] then
							queueRegisterButton(model)
						end
					end)
				end
				return
			end

			if not _missingPartWarned[model] then
				_missingPartWarned[model] = true
				warn(("[WorldButtonManager] Button missing Top (or any BasePart): %s"):format(model:GetFullName()))
			end
			return
		end

		_missingPartWarned[model] = nil
		_streamingRetryScheduled[model] = nil
		registerButton(model, top, base, okG, okL)
	end)
end

local function isVisualDown(state)
	if chooseHoldable(state.Model) then
		return state.PressedByClick or state.PressedByStep
	end
	return state.ClickHeld or state.StepHeld
end

local function refreshPressedVisual(state)
	if not state.Enabled then
		applyPressMaterial(state, false)
		return
	end

	if isVisualDown(state) then
		playPress(state, "MODE", true)
	else
		applyPressMaterial(state, false)
	end
end

local function onModelClickableRuleChanged(model)
	local st = _buttons[model]
	if not st then return end
	syncClickableState(st)
	refreshPressedVisual(st)
end

local function onModelSteppableRuleChanged(model)
	local st = _buttons[model]
	if not st then return end
	if not isSteppable(model) then
		clearStepInputState(st)
	end
	refreshPressedVisual(st)
end

local function onModelHoldRuleChanged(model)
	local st = _buttons[model]
	if not st then return end

	if _hovered == st then _hovered = nil end
	if _activeClick == st then _activeClick = nil end
	destroyHighlight(st)

	st.ClickHeld = false
	st.StepHeld = false
	st.PressedByClick = false
	st.PressedByStep = false
	table.clear(st.TouchingParts)

	if st.Enabled then
		playRelease(st, "MODE", true)
	else
		applyPressMaterial(st, false)
	end
end

local function onModelPressVisualRuleChanged(model)
	local st = _buttons[model]
	if not st then return end
	refreshPressedVisual(st)
end

local function onModelHighlightRuleChanged(model)
	local st = _buttons[model]
	if not st then return end
	if st.Highlight then
		applyHighlightBinding(st)
	end
end

-- =========================
-- Start / Defaults
-- =========================

function WorldButtonManager.Start(config)
	if _started then return end
	_started = true

	if config then
		local configAnim = normalizeAnimType(config.DefaultAnimType)
		if configAnim then
			_defaultAnimType = configAnim
		end
		if typeof(config.Holdable) == "boolean" then
			_defaultHoldable = config.Holdable
		end
		if typeof(config.CooldownTime) == "number" and config.CooldownTime > 0 then
			_defaultCooldown = config.CooldownTime
		end
		if typeof(config.NoHoldPressDuration) == "number" then
			_defaultNoHoldPressDuration = math.clamp(config.NoHoldPressDuration, 0, 0.5)
		end
		if typeof(config.NoHoldPressReleaseDelay) == "number" then
			_defaultNoHoldPressDuration = math.clamp(config.NoHoldPressReleaseDelay, 0, 0.5)
		end
		if typeof(config.ClickDistance) == "number" and config.ClickDistance > 0 then
			_clickDistance = config.ClickDistance
		end
		local pressedMode = normalizePressColorMode(config.PressedColorMode)
		if pressedMode then
			_defaultPressColorMode = pressedMode
		end
		if typeof(config.LightenPressedColor) == "boolean" then
			_defaultPressColorMode = config.LightenPressedColor and "LIGHTEN" or "DARKEN"
		end
		local highlightMode = normalizeHighlightMode(config.HighlightMode)
		if highlightMode then
			_defaultHighlightMode = highlightMode
		end
		if typeof(config.HighlightTopOnly) == "boolean" then
			_defaultHighlightMode = config.HighlightTopOnly and "TOP" or "ALL"
		end
	end

	bindServerBridge(config)

	-- Character tracking for step checks
	local function onChar(char)
		_character = char
		for _, st in pairs(_buttons) do
			st.PressedByStep = false
			st.StepHeld = false
			table.clear(st.TouchingParts)
			if chooseHoldable(st.Model) then
				updateHoldVisual(st)
			end
		end
	end

	LocalPlayer.CharacterAdded:Connect(onChar)
	if LocalPlayer.Character then
		onChar(LocalPlayer.Character)
	end

	-- Mouse hold: press on begin, release on end (hovered button)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed then return end
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end

		local hovered = _hovered
		if not hovered then return end
		if not hovered.Enabled then return end
		if not isClickable(hovered.Model) then return end

		_activeClick = hovered
		UiSfx.PlayClick()

		if chooseHoldable(hovered.Model) then
			fireButtonActivationWatches(hovered.Model, "CLICK", "CLICK", "PRESS")
			hovered.PressedByClick = true
			updateHoldVisual(hovered)
		else
			hovered.ClickHeld = true
			startNoHoldLoop(hovered)
		end
	end)

	UserInputService.InputEnded:Connect(function(input, gameProcessed)
		if gameProcessed then return end
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end

		local active = _activeClick
		if not active then return end
		_activeClick = nil

		if chooseHoldable(active.Model) then
			active.PressedByClick = false
			updateHoldVisual(active)
		else
			active.ClickHeld = false
		end
	end)

	-- Initial scan for globals
	for _, inst in ipairs(CollectionService:GetTagged(TAG_GLOBAL)) do
		queueRegisterButton(inst)
	end

	-- Tag add/remove
	CollectionService:GetInstanceAddedSignal(TAG_GLOBAL):Connect(queueRegisterButton)
	CollectionService:GetInstanceRemovedSignal(TAG_GLOBAL):Connect(function(inst)
		if inst:IsA("Model") then
			local m = inst
			local st = _buttons[m]
			if st then
				st.TrackedByGlobal = false
				local _, okL = isEligibleToTrack(m)
				st.TrackedByLocal = okL
				if not okL then
					cleanupButton(m)
				end
			end
		end
	end)

	CollectionService:GetInstanceAddedSignal(TAG_LOCAL):Connect(function(inst)
		if inst:IsA("Model") then
			queueRegisterButton(inst)
		end
	end)

	CollectionService:GetInstanceRemovedSignal(TAG_LOCAL):Connect(function(inst)
		if inst:IsA("Model") then
			local m = inst
			local st = _buttons[m]
			if st then
				st.TrackedByLocal = false
				if not st.TrackedByGlobal then
					cleanupButton(m)
				end
			end
		end
	end)

	local function connectModelTagChange(tagName, callback)
		CollectionService:GetInstanceAddedSignal(tagName):Connect(function(inst)
			if inst:IsA("Model") then
				callback(inst)
			end
		end)
		CollectionService:GetInstanceRemovedSignal(tagName):Connect(function(inst)
			if inst:IsA("Model") then
				callback(inst)
			end
		end)
	end

	connectModelTagChange(TAG_NOCLICK, onModelClickableRuleChanged)
	connectModelTagChange(TAG_NOSTEP, onModelSteppableRuleChanged)
	connectModelTagChange(TAG_HOLD, onModelHoldRuleChanged)
	connectModelTagChange(TAG_NOHOLD, onModelHoldRuleChanged)
	connectModelTagChange(TAG_ANIM_BASIC, onModelPressVisualRuleChanged)
	connectModelTagChange(TAG_ANIM_TACTILE, onModelPressVisualRuleChanged)
	connectModelTagChange(TAG_ANIM_SQUISHY, onModelPressVisualRuleChanged)
	connectModelTagChange(TAG_ANIM_JELLY, onModelPressVisualRuleChanged)
	connectModelTagChange(TAG_LIGHTEN, onModelPressVisualRuleChanged)
	connectModelTagChange(TAG_LIGHTEN_LEGACY, onModelPressVisualRuleChanged)
	connectModelTagChange(TAG_DARKEN, onModelPressVisualRuleChanged)
	connectModelTagChange(TAG_GLOW, onModelPressVisualRuleChanged)
	connectModelTagChange(TAG_HIGHLIGHT_ALL, onModelHighlightRuleChanged)
	connectModelTagChange(TAG_HIGHLIGHT_TOP, onModelHighlightRuleChanged)

	dprint("Started. DefaultAnim=", _defaultAnimType, "Holdable=", _defaultHoldable, "Cooldown=", _defaultCooldown, "NoHoldPressDuration=", _defaultNoHoldPressDuration, "PressColor=", _defaultPressColorMode, "Highlight=", _defaultHighlightMode)
end

function WorldButtonManager.SetDefaultAnimType(animType)
	local t = normalizeAnimType(animType)
	if not t then return end
	if _defaultAnimType == t then return end
	_defaultAnimType = t
	for _, st in pairs(_buttons) do
		refreshPressedVisual(st)
	end
end

function WorldButtonManager.SetDefaultHoldable(holdable)
	_defaultHoldable = holdable
	-- reset visuals to safe “up” state
	for _, st in pairs(_buttons) do
		st.ClickHeld = false
		st.StepHeld = false
		st.PressedByClick = false
		st.PressedByStep = false
		table.clear(st.TouchingParts)
		playRelease(st, "MODE", true)
	end
end

function WorldButtonManager.SetDefaultCooldown(seconds)
	if typeof(seconds) ~= "number" or seconds <= 0 then return end
	_defaultCooldown = seconds
end

function WorldButtonManager.SetDefaultNoHoldPressDuration(seconds)
	if typeof(seconds) ~= "number" then return end
	_defaultNoHoldPressDuration = math.clamp(seconds, 0, 0.5)
end

function WorldButtonManager.SetDefaultPressColorMode(mode)
	local normalized = normalizePressColorMode(mode)
	if not normalized then return end
	if _defaultPressColorMode == normalized then return end
	_defaultPressColorMode = normalized
	for _, st in pairs(_buttons) do
		refreshPressedVisual(st)
	end
end

function WorldButtonManager.SetDefaultLightenMode(enabled)
	if typeof(enabled) ~= "boolean" then return end
	WorldButtonManager.SetDefaultPressColorMode(enabled and "LIGHTEN" or "DARKEN")
end

function WorldButtonManager.SetDefaultHighlightMode(mode)
	local normalized = normalizeHighlightMode(mode)
	if not normalized then return end
	if _defaultHighlightMode == normalized then return end
	_defaultHighlightMode = normalized
	for _, st in pairs(_buttons) do
		if st.Highlight then
			applyHighlightBinding(st)
		end
	end
end

-- =========================
-- Roots (local-tag activation)
-- =========================

function WorldButtonManager.RegisterRoot(rootInst)
	if _roots[rootInst] then return end
	_roots[rootInst] = { Conns = {} }

	-- scan existing
	for _, d in ipairs(rootInst:GetDescendants()) do
		if d:IsA("Model") and CollectionService:HasTag(d, TAG_LOCAL) then
			queueRegisterButton(d)
		end
	end
	if rootInst:IsA("Model") and CollectionService:HasTag(rootInst, TAG_LOCAL) then
		queueRegisterButton(rootInst)
	end

	-- live adds/removes
	local rs = _roots[rootInst]
	table.insert(rs.Conns, rootInst.DescendantAdded:Connect(function(d)
		if d:IsA("Model") and CollectionService:HasTag(d, TAG_LOCAL) then
			queueRegisterButton(d)
		end
	end))

	table.insert(rs.Conns, rootInst.DescendantRemoving:Connect(function(d)
		if d:IsA("Model") then
			local m = d
			local st = _buttons[m]
			if st and st.TrackedByLocal then
				local byG, byL = isEligibleToTrack(m)
				st.TrackedByGlobal = byG
				st.TrackedByLocal = byL
				if not byG and not byL then
					cleanupButton(m)
				end
			end
		end
	end))

	-- catch already-tagged locals under this root
	for _, inst in ipairs(CollectionService:GetTagged(TAG_LOCAL)) do
		if inst:IsA("Model") and inst:IsDescendantOf(rootInst) then
			queueRegisterButton(inst)
		end
	end
end

function WorldButtonManager.UnregisterRoot(rootInst)
	local rs = _roots[rootInst]
	if not rs then return end
	disconnectAll(rs.Conns)
	_roots[rootInst] = nil

	for m, st in pairs(_buttons) do
		if st.TrackedByLocal and not st.TrackedByGlobal then
			local _, okL = isEligibleToTrack(m)
			st.TrackedByLocal = okL
			if not okL then
				cleanupButton(m)
			end
		end
	end
end

-- =========================
-- Enable/Disable
-- =========================

function WorldButtonManager.IsEnabled(buttonModel)
	if not (buttonModel and buttonModel:IsA("Model")) then
		return true
	end
	local st = _buttons[buttonModel]
	if st then return st.Enabled end
	local desired = _desiredEnabled[buttonModel]
	if desired == nil then return true end
	return desired
end

function WorldButtonManager.SetEnabled(buttonModel, enabled)
	if not (buttonModel and buttonModel:IsA("Model")) then return end
	local model = buttonModel
	_desiredEnabled[model] = enabled

	local st = _buttons[model]
	if st then
		if st.Enabled == enabled then return end

		if not enabled then
			if _hovered == st then _hovered = nil end
			if _activeClick == st then _activeClick = nil end
			destroyHighlight(st)

			st.ClickHeld = false
			st.StepHeld = false
			st.PressedByClick = false
			st.PressedByStep = false
			table.clear(st.TouchingParts)

			table.clear(st.Attention)
			for k in pairs(st.AttentionByKind) do
				table.clear(st.AttentionByKind[k])
			end
			clearServerAttentionIdsForModel(model)
		end

		st.Enabled = enabled
		if enabled then
			playEnabledVisual(st, true)
		else
			playDisabledVisual(st, true)
		end
		return
	end

	-- not registered yet, but if eligible, queue it so desired state applies when it resolves
	if _started then
		local byG, byL = isEligibleToTrack(model)
		if byG or byL then
			queueRegisterButton(model)
		end
	end
end

function WorldButtonManager.Disable(buttonModel)
	WorldButtonManager.SetEnabled(buttonModel, false)
end

function WorldButtonManager.Enable(buttonModel)
	WorldButtonManager.SetEnabled(buttonModel, true)
end

-- =========================
-- Per-button activation watch
-- =========================

function WorldButtonManager.WatchButtonActivated(buttonModel, callback, options)
	if not (buttonModel and buttonModel:IsA("Model")) then
		return { Disconnect = function() end }
	end
	if typeof(callback) ~= "function" then
		return { Disconnect = function() end }
	end

	local when = "PRESS"
	if typeof(options) == "table" then
		local rawWhen = options.When
		if typeof(rawWhen) ~= "string" then
			rawWhen = options.when
		end
		if typeof(rawWhen) == "string" then
			when = normalizeWatchWhen(string.upper(rawWhen))
		end
	elseif typeof(options) == "string" then
		when = normalizeWatchWhen(string.upper(options))
	end

	_nextButtonWatchId += 1
	local watchId = _nextButtonWatchId

	local modelWatches = _buttonActivationWatches[buttonModel]
	if not modelWatches then
		modelWatches = {}
		_buttonActivationWatches[buttonModel] = modelWatches
	end
	modelWatches[watchId] = {
		Callback = callback,
		When = when,
	}

	local connected = true
	local connection = {}

	function connection:Disconnect()
		if not connected then return end
		connected = false

		local activeWatches = _buttonActivationWatches[buttonModel]
		if not activeWatches then return end

		activeWatches[watchId] = nil
		if next(activeWatches) == nil then
			_buttonActivationWatches[buttonModel] = nil
		end
	end

	return connection
end

function WorldButtonManager.UnwatchButtonActivated(connection)
	if typeof(connection) ~= "table" then return end
	if typeof(connection.Disconnect) ~= "function" then return end
	connection:Disconnect()
end

-- =========================
-- List / Closest
-- =========================

function WorldButtonManager.GetButtons()
	local list = {}
	for m in pairs(_buttons) do
		table.insert(list, m)
	end
	return list
end

function WorldButtonManager.FindClosestButton(pos, maxDist)
	local char = LocalPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	local origin = pos or (hrp and hrp.Position)
	if not origin then return nil end

	local best = nil
	local bestD = maxDist or math.huge

	for m, st in pairs(_buttons) do
		if st.Enabled then
			local d = (st.Top.Position - origin).Magnitude
			if d < bestD then
				bestD = d
				best = m
			end
		end
	end

	return best
end

-- =========================
-- Attention FX
-- =========================

local function nextAttentionId()
	_nextAttentionId += 1
	return _nextAttentionId
end

local function addAttention(state, kind, opts)
	if not state.Enabled then return -1 end

	local speed = ATTENTION_DEFAULT_SPEED
	local loops = ATTENTION_DEFAULT_LOOPS
	local untilPressed = false
	local untilStop = false

	if opts then
		if typeof(opts.speed) == "number" and opts.speed > 0 then speed = opts.speed end
		if typeof(opts.loops) == "number" then loops = opts.loops end
		if typeof(opts.untilPressed) == "boolean" then untilPressed = opts.untilPressed end
		if typeof(opts.untilStop) == "boolean" then untilStop = opts.untilStop end
	end

	local id = nextAttentionId()
	local handle = {
		id = id,
		kind = kind, -- "PULSE"|"VIBRATE"|"SHINE"
		startTime = os.clock(),
		speed = speed,
		loops = loops, -- if <0 => infinite, unless untilStop
		untilPressed = untilPressed,
		untilStop = untilStop,
		seed = math.random(1, 10000),
	}

	state.Attention[id] = handle
	state.AttentionByKind[kind][id] = true
	markRenderActive(state, true)
	return id
end

function WorldButtonManager.Pulse(buttonModel, opts)
	if not (buttonModel and buttonModel:IsA("Model")) then return -1 end
	local st = _buttons[buttonModel]
	if not st then return -1 end
	return addAttention(st, "PULSE", opts)
end

function WorldButtonManager.Vibrate(buttonModel, opts)
	if not (buttonModel and buttonModel:IsA("Model")) then return -1 end
	local st = _buttons[buttonModel]
	if not st then return -1 end
	return addAttention(st, "VIBRATE", opts)
end

function WorldButtonManager.Shine(buttonModel, opts)
	if not (buttonModel and buttonModel:IsA("Model")) then return -1 end
	local st = _buttons[buttonModel]
	if not st then return -1 end
	return addAttention(st, "SHINE", opts)
end

function WorldButtonManager.StopAttention(buttonModel, attentionId)
	if not (buttonModel and buttonModel:IsA("Model")) then return end
	local st = _buttons[buttonModel]
	if not st then return end

	if stopAttentionHandleSmooth(st, attentionId) then
		clearServerAttentionIdsByLocalId(buttonModel, attentionId)
	end
end

function WorldButtonManager.StopAllAttention(buttonModel)
	if not (buttonModel and buttonModel:IsA("Model")) then return end
	local st = _buttons[buttonModel]
	if not st then return end
	stopAllAttentionHandlesSmooth(st)
	clearServerAttentionIdsForModel(buttonModel)
end

return WorldButtonManager
