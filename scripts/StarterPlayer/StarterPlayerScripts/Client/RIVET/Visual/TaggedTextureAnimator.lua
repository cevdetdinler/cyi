-- TaggedTextureAnimator.lua
-- Client-side texture offset animator driven by CollectionService tags.
--
-- API:
--   local TaggedTextureAnimator = require(Client.RIVET.Visual.TaggedTextureAnimator)
--   TaggedTextureAnimator.Start({
--   	TagName = "AnimatedConveyorTexture", -- CollectionService tag to animate
--   	SpeedAttributeName = "AnimatedConveyorTextureSpeed", -- numeric workspace attribute, studs per second
--   	DefaultSpeed = 4, -- studs per second
--   	OffsetStart = 0, -- movement delta start
--   	OffsetEnd = 4, -- movement delta end
--   })
--
-- NOTES:
--   Runs on the client because visual tweens should not be driven on the server.
--   Change workspace[SpeedAttributeName] while the game is running to restart the
--   proxy tween at the new speed. A speed of 0 stops movement.
--   Each texture keeps the OffsetStudsV value authored in Workspace as its base
--   offset, then the tweened movement delta is added on top.

local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")

local TaggedTextureAnimator = {}

local DefaultConfig = {
	TagName = "AnimatedConveyorTexture",
	SpeedAttributeName = "AnimatedConveyorTextureSpeed",
	DefaultSpeed = 4,
	OffsetStart = 0,
	OffsetEnd = 4,
}

local Started = false
local Config = nil
local ActiveTextures = {}
local TagAddedConnection = nil
local TagRemovedConnection = nil
local SpeedChangedConnection = nil
local OffsetProxy = nil
local ProxyChangedConnection = nil
local ActiveTween = nil
local Speed = 0

local function ReadNumber(Value, Default)
	if type(Value) == "number" and Value == Value then
		return Value
	end

	return Default
end

local function MergeConfig(Overrides)
	local Merged = {}
	for Key, Value in pairs(DefaultConfig) do
		Merged[Key] = Value
	end

	if type(Overrides) ~= "table" then
		return Merged
	end

	if type(Overrides.TagName) == "string" and Overrides.TagName ~= "" then
		Merged.TagName = Overrides.TagName
	end
	if type(Overrides.SpeedAttributeName) == "string" and Overrides.SpeedAttributeName ~= "" then
		Merged.SpeedAttributeName = Overrides.SpeedAttributeName
	end

	Merged.DefaultSpeed = ReadNumber(Overrides.DefaultSpeed, Merged.DefaultSpeed)
	Merged.OffsetStart = ReadNumber(Overrides.OffsetStart, Merged.OffsetStart)
	Merged.OffsetEnd = ReadNumber(Overrides.OffsetEnd, Merged.OffsetEnd)

	return Merged
end

local function GetSpeed()
	local AttributeSpeed = workspace:GetAttribute(Config.SpeedAttributeName)
	return ReadNumber(AttributeSpeed, Config.DefaultSpeed)
end

local function RefreshSpeed()
	Speed = math.max(0, GetSpeed())
end

local function StopTexture(Texture)
	ActiveTextures[Texture] = nil
end

local function HasOffsetStudsV(InstanceObject)
	local Ok = pcall(function()
		return InstanceObject.OffsetStudsV
	end)
	return Ok
end

local function GetMovementDistance()
	return math.abs(Config.OffsetEnd - Config.OffsetStart)
end

local function GetCurrentDelta()
	return OffsetProxy and OffsetProxy.Value or 0
end

local function StartTexture(Texture)
	StopTexture(Texture)

	if typeof(Texture) ~= "Instance" or not Texture:IsDescendantOf(game) then
		return
	end
	if not HasOffsetStudsV(Texture) then
		return
	end

	local Distance = GetMovementDistance()
	local BaseOffset = Texture.OffsetStudsV
	if Speed <= 0 or Distance <= 0 then
		Texture.OffsetStudsV = BaseOffset
		return
	end

	ActiveTextures[Texture] = BaseOffset
	Texture.OffsetStudsV = BaseOffset + GetCurrentDelta()
end

local function ApplyDelta(Delta)
	for Texture, BaseOffset in pairs(ActiveTextures) do
		if Texture:IsDescendantOf(game) then
			Texture.OffsetStudsV = BaseOffset + Delta
		else
			ActiveTextures[Texture] = nil
		end
	end
end

local function StopProxyTween()
	if ActiveTween then
		ActiveTween:Cancel()
		ActiveTween = nil
	end

	if ProxyChangedConnection then
		ProxyChangedConnection:Disconnect()
		ProxyChangedConnection = nil
	end

	if OffsetProxy then
		OffsetProxy:Destroy()
		OffsetProxy = nil
	end
end

local function StartProxyTween()
	StopProxyTween()

	local Distance = GetMovementDistance()
	if Speed <= 0 or Distance <= 0 then
		ApplyDelta(0)
		return
	end

	OffsetProxy = Instance.new("NumberValue")
	OffsetProxy.Value = 0
	ProxyChangedConnection = OffsetProxy.Changed:Connect(ApplyDelta)

	local Duration = Distance / Speed
	ActiveTween = TweenService:Create(OffsetProxy, TweenInfo.new(Duration, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1), {
		Value = Distance,
	})

	ApplyDelta(0)
	ActiveTween:Play()
end

local function RestartAllTextures()
	for _, Texture in ipairs(CollectionService:GetTagged(Config.TagName)) do
		if not ActiveTextures[Texture] then
			StartTexture(Texture)
		end
	end
end

function TaggedTextureAnimator.Start(Overrides)
	if Started then
		return
	end

	Started = true
	Config = MergeConfig(Overrides)
	Speed = 0
	RefreshSpeed()

	for _, Texture in ipairs(CollectionService:GetTagged(Config.TagName)) do
		StartTexture(Texture)
	end
	StartProxyTween()

	TagAddedConnection = CollectionService:GetInstanceAddedSignal(Config.TagName):Connect(StartTexture)
	TagRemovedConnection = CollectionService:GetInstanceRemovedSignal(Config.TagName):Connect(StopTexture)
	SpeedChangedConnection = workspace:GetAttributeChangedSignal(Config.SpeedAttributeName):Connect(function()
		RefreshSpeed()
		RestartAllTextures()
		StartProxyTween()
	end)
end

function TaggedTextureAnimator.Stop()
	if not Started then
		return
	end

	Started = false

	if TagAddedConnection then
		TagAddedConnection:Disconnect()
		TagAddedConnection = nil
	end
	if TagRemovedConnection then
		TagRemovedConnection:Disconnect()
		TagRemovedConnection = nil
	end
	if SpeedChangedConnection then
		SpeedChangedConnection:Disconnect()
		SpeedChangedConnection = nil
	end
	StopProxyTween()

	local Textures = {}
	for Texture in pairs(ActiveTextures) do
		table.insert(Textures, Texture)
	end

	for _, Texture in ipairs(Textures) do
		StopTexture(Texture)
	end
end

return TaggedTextureAnimator
