local humanoid = script.Parent:FindFirstChild("Humanoid")
local idle = humanoid:LoadAnimation(script.Idle)
local wave = humanoid:LoadAnimation(script.Wave)

wave.Priority = Enum.AnimationPriority.Action4
idle:Play()

while wait(math.random(5,10)) do
	wave:Play()
	wave.Looped = false
end