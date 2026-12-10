-- AchievementRewardController.luau
-- The celebration when an achievement stage is claimed.
--
-- Driven by a SERVER event rather than the click, so the effect only fires on a claim the server
-- actually accepted. Firing it from the button would let a player spam fireworks by clicking a
-- reward they have not earned.
--
-- API:
--   AchievementRewardController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local FireworkEffect = require(script.Parent.Parent:WaitForChild("Effects"):WaitForChild("FireworkEffect"))

local AchievementRewardController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

-- Three, spread around the player rather than stacked on one spot.
local FireworkCount = 3
local SpreadStuds = 7
-- Played when a stage is CLAIMED, alongside the fireworks.
local SoundName = "LevelCompleted"

local function PlayClaimSound()
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(SoundName, true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	local Sound = Template:Clone()
	Sound.Parent = SoundService
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 3))
	Sound:Play()
end

local function PlayFireworks()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	local Origin = Root.Position

	-- Placed evenly AROUND the player rather than at random: three random points can land almost on
	-- top of each other and read as one firework rather than three.
	for Index = 1, FireworkCount do
		local Angle = (math.pi * 2) * ((Index - 1) / FireworkCount)
		local Offset = Vector3.new(math.cos(Angle) * SpreadStuds, 0, math.sin(Angle) * SpreadStuds)

		FireworkEffect.Play(Origin + Offset, {
			AssetFolder = "FX_Assets",
			AssetName = "Firework",
			Count = 1,
			StartHeight = 2,
			LaunchStuds = 14,
			LaunchSeconds = 0.4,
			BurstSeconds = 0.25,
			FlySeconds = 0.4,
			SpreadStuds = 0,
			-- Staggered slightly so they do not all burst on the same frame, which reads as one
			-- large bang rather than three.
			StaggerSeconds = Index * 0.12,
			HeightVariance = 0,
		})
	end
end

function AchievementRewardController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Achievements = Communication:WaitForChild("GAME"):WaitForChild("Achievements")
		local Claimed = Achievements:WaitForChild("Claimed")

		Claimed.OnClientEvent:Connect(function()
			PlayClaimSound()
			PlayFireworks()
		end)
	end)
end

return AchievementRewardController
