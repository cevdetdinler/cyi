-- AnimationTrackCache.lua
-- Caches animation tracks per animator-like object so repeated play/get calls
-- reuse the same loaded track instead of loading duplicate instances.
--
-- API:
--   AnimationTrackCache.Get(Animator, Animation) -> AnimationTrack
--   AnimationTrackCache.Play(Animator, Animation, Priority?)
--   AnimationTrackCache.Stop(Animator, Animation)

local AnimationTrackCache = {}

AnimationTrackCache.Loaded = {}

local CleanupKey = "_cleanup"

local function IsTrack(Value)
	return type(Value) == "userdata" and Value.Stop and Value.Play
end

local function Cleanup(Onto)
	local Cache = AnimationTrackCache.Loaded[Onto]
	if not Cache then
		return
	end
	for Key, Value in Cache do
		if Key ~= CleanupKey and IsTrack(Value) then
			pcall(function()
				Value:Stop()
			end)
		end
	end
	AnimationTrackCache.Loaded[Onto] = nil
end

local function EnsureCleanup(Onto)
	local Cache = AnimationTrackCache.Loaded[Onto]
	if not Cache or Cache[CleanupKey] then
		return
	end
	Cache[CleanupKey] = true
	local Conn
	Conn = Onto.Destroying:Connect(function()
		Conn:Disconnect()
		Conn = nil
		Cleanup(Onto)
	end)
end

local function GetCache(Onto)
	if not AnimationTrackCache.Loaded[Onto] then
		AnimationTrackCache.Loaded[Onto] = {}
		EnsureCleanup(Onto)
	end
	return AnimationTrackCache.Loaded[Onto]
end

function AnimationTrackCache.Get(Onto, Anim)
	local Name = Anim.AnimationId
	local Cache = GetCache(Onto)
	if not Cache[Name] then
		Cache[Name] = Onto:LoadAnimation(Anim)
	end
	return Cache[Name]
end

function AnimationTrackCache.Play(Onto, Anim, Priority)
	local Name = Anim.AnimationId
	local Cache = GetCache(Onto)
	if not Cache[Name] then
		Cache[Name] = Onto:LoadAnimation(Anim)
		if Priority then
			Cache[Name].Priority = Priority
		end
	end
	Cache[Name]:Play()
end

function AnimationTrackCache.Stop(Onto, Anim)
	local Cache = AnimationTrackCache.Loaded[Onto]
	if not Cache then
		return
	end
	local Name = Anim.AnimationId
	local Track = Cache[Name]
	if not Track or not IsTrack(Track) then
		return
	end
	pcall(function()
		Track:Stop()
	end)
end

return AnimationTrackCache
