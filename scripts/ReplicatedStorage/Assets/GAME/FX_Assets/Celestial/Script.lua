local R = script.Parent:WaitForChild("R")
local L = script.Parent:WaitForChild("L")

local Rot = 0
local RunService = game:GetService("RunService")

local Distance = 4.3
RunService.RenderStepped:Connect(function(DT)
	Rot += DT*50

	local P1 = CFrame.new()*CFrame.Angles(0,math.rad(Rot),0).LookVector*Distance
	local P2 = CFrame.new()*CFrame.Angles(0,math.rad(Rot),0).LookVector*-Distance

	R.Position = P1 + Vector3.new(0,math.sin(tick()),0)
	L.Position = P2 + Vector3.new(0,math.sin(tick() + 4),0)
end)