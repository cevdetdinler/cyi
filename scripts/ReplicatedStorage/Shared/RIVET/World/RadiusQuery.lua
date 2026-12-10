-- RadiusQuery.lua
-- Stateless helper for evaluating distance-based or forward-cone influence.
--
-- API:
--   RadiusQuery.CreateArea(OriginCFrame, Options) -> Area
--   RadiusQuery.GetInfluence(Area, Position) -> number
--   RadiusQuery.Contains(Area, Position) -> boolean
--   RadiusQuery.GetPositionInfluence(OriginCFrame, Position, Options) -> number
--   RadiusQuery.IsPositionInArea(OriginCFrame, Position, Options) -> boolean

local RadiusQuery = {}

local RadiusMode = "Radius"
local ForwardConeMode = "ForwardCone"
local MinimumDistanceSquared = 0.0001

RadiusQuery.Modes = {
	Radius = RadiusMode,
	ForwardCone = ForwardConeMode,
}

local function GetHorizontalVector(Vector)
	return Vector3.new(Vector.X, 0, Vector.Z)
end

local function GetHorizontalLookVector(OriginCFrame)
	local LookVector = GetHorizontalVector(OriginCFrame.LookVector)
	if LookVector:Dot(LookVector) <= MinimumDistanceSquared then
		return Vector3.new(0, 0, -1)
	end

	return LookVector.Unit
end

function RadiusQuery.CreateArea(OriginCFrame, Options)
	Options = Options or {}

	local Mode = Options.Mode or RadiusMode
	local Radius = Options.Radius or 0
	local Distance = Options.Distance or Radius
	local AngleDegrees = math.clamp(Options.AngleDegrees or 360, 0, 360)
	local HalfAngleRadians = math.rad(AngleDegrees * 0.5)

	return {
		Mode = Mode,
		Origin = OriginCFrame.Position,
		LookVector = GetHorizontalLookVector(OriginCFrame),
		RadiusSquared = Radius * Radius,
		DistanceSquared = Distance * Distance,
		CosHalfAngle = math.cos(HalfAngleRadians),
	}
end

function RadiusQuery.GetInfluence(Area, Position)
	local Delta = GetHorizontalVector(Position - Area.Origin)
	local DistanceSquared = Delta:Dot(Delta)
	local MaxDistanceSquared = Area.RadiusSquared

	if Area.Mode == ForwardConeMode then
		MaxDistanceSquared = Area.DistanceSquared
		if DistanceSquared > Area.DistanceSquared then
			return 0
		end

		if DistanceSquared > MinimumDistanceSquared and Delta.Unit:Dot(Area.LookVector) < Area.CosHalfAngle then
			return 0
		end
	elseif DistanceSquared > Area.RadiusSquared then
		return 0
	end

	if MaxDistanceSquared <= MinimumDistanceSquared then
		return 1
	end

	local DistanceAlpha = math.sqrt(DistanceSquared / MaxDistanceSquared)
	return math.clamp(1 - DistanceAlpha, 0, 1)
end

function RadiusQuery.Contains(Area, Position)
	return RadiusQuery.GetInfluence(Area, Position) > 0
end

function RadiusQuery.GetPositionInfluence(OriginCFrame, Position, Options)
	local Area = RadiusQuery.CreateArea(OriginCFrame, Options)
	return RadiusQuery.GetInfluence(Area, Position)
end

function RadiusQuery.IsPositionInArea(OriginCFrame, Position, Options)
	return RadiusQuery.GetPositionInfluence(OriginCFrame, Position, Options) > 0
end

return RadiusQuery
