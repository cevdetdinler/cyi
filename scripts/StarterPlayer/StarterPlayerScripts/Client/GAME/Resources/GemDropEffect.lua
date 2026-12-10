-- GemDropEffect.luau
-- The rare gem drop from hitting a node: a few gem icons pop out onto the ground, sit there briefly,
-- then fly into the player, with the "Gems" sound when they arrive.
--
-- PURELY VISUAL. The server rolled the drop and already added the gems to Wallet.Gems before it fired
-- GemDrop at this player, so nothing here grants, collects or can be exploited, and walking away
-- still keeps the gems.
--
-- Tuning lives in Shared.CONFIG.Content.ResourceNodeCatalog.GemDrop.
--
-- API:
--   GemDropEffect.Start()                 listens on Communication.GAME.Resources.GemDrop
--   GemDropEffect.Play(Origin, Amount)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))
-- Same Particles gate the fruit and material pops use (POTATO MODE forces it off without writing it).
local SettingsApplyController = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("SettingsApplyController"))
-- Holds the gems back from the wallet bar until the sound plays, so the count ticks up on arrival.
local CurrencyDisplayHold = require(script.Parent.Parent:WaitForChild("Inventory"):WaitForChild("CurrencyDisplayHold"))

local GemDropEffect = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

-- Hard cap on icons per drop, whatever the config says, so a big number can never spam parts.
local MAX_ICONS = 10

local function GetConfig()
	return ResourceNodeCatalog.GemDrop
end

local function GetRootPart()
	local Character = LocalPlayer.Character
	return Character and Character:FindFirstChild("HumanoidRootPart")
end

local function PlaySound()
	local Config = GetConfig()
	local SoundName = Config and Config.SoundName
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and SoundName and Sfx:FindFirstChild(SoundName, true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	-- Played on SoundService rather than the character, so it is heard at full volume like any other
	-- pickup of your own and a respawn mid-flight cannot cut it off.
	local Sound = Template:Clone()
	Sound.Parent = SoundService
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2) + 0.5)
	Sound:Play()
end

-- Where the ground is below a point, ignoring characters and our own icons. Falls back to the node's
-- base height when nothing is hit (a node over water, say).
local RayParams = RaycastParams.new()
RayParams.FilterType = Enum.RaycastFilterType.Exclude

local function GroundBelow(Position, FallbackY)
	local Ignore = {}
	for _, Player in ipairs(Players:GetPlayers()) do
		if Player.Character then
			table.insert(Ignore, Player.Character)
		end
	end
	RayParams.FilterDescendantsInstances = Ignore

	local Result = workspace:Raycast(Position + Vector3.new(0, 4, 0), Vector3.new(0, -30, 0), RayParams)
	return Result and Result.Position.Y or FallbackY
end

-- One gem: an invisible anchored part carrying a camera-facing billboard with the gem icon.
local function BuildIcon(Config)
	local Part = Instance.new("Part")
	Part.Name = "_GemDrop"
	Part.Size = Vector3.new(0.2, 0.2, 0.2)
	Part.Transparency = 1
	Part.Anchored = true
	Part.CanCollide = false
	Part.CanQuery = false
	Part.CanTouch = false
	Part.CastShadow = false
	Part.Locked = true

	local Studs = tonumber(Config.IconStuds) or 1.6
	local Billboard = Instance.new("BillboardGui")
	Billboard.Name = "Icon"
	Billboard.Size = UDim2.fromScale(Studs, Studs)
	Billboard.LightInfluence = 0
	Billboard.AlwaysOnTop = false
	Billboard.ResetOnSpawn = false
	Billboard.Adornee = Part
	Billboard.Parent = Part

	local Image = Instance.new("ImageLabel")
	Image.Name = "Gem"
	Image.BackgroundTransparency = 1
	Image.Size = UDim2.fromScale(1, 1)
	Image.AnchorPoint = Vector2.new(0.5, 0.5)
	Image.Position = UDim2.fromScale(0.5, 0.5)
	Image.Image = Config.Image or ""
	Image.ScaleType = Enum.ScaleType.Fit
	Image.Parent = Billboard

	return Part, Billboard, Image
end

function GemDropEffect.Play(Origin, Amount)
	local Config = GetConfig()
	if not Config or Config.Enabled == false or typeof(Origin) ~= "Vector3" then
		return
	end

	local Count = math.clamp(math.floor(tonumber(Amount) or 1), 1, MAX_ICONS)

	-- The bar shows the wallet MINUS this until the sound plays. The server fires this remote before it
	-- touches the wallet, so the hold is in place before the new balance arrives.
	local HoldToken = CurrencyDisplayHold.Hold("Gems", math.max(0, math.floor(tonumber(Amount) or 0)))
	local function Land()
		PlaySound()
		CurrencyDisplayHold.Release(HoldToken)
	end

	-- Particles off: no icons, but the sound still plays - the gems were still earned.
	if SettingsApplyController.GetSetting("Particles") == false then
		task.delay((tonumber(Config.PopSeconds) or 0.35) + (tonumber(Config.RestSeconds) or 0.5), Land)
		return
	end

	local PopSeconds = tonumber(Config.PopSeconds) or 0.35
	local PopHeight = tonumber(Config.PopHeight) or 4
	local Spread = tonumber(Config.PopSpread) or 3.5
	local GroundOffset = tonumber(Config.GroundOffset) or 0.8
	local RestSeconds = tonumber(Config.RestSeconds) or 0.5
	local FlySeconds = tonumber(Config.FlySeconds) or 0.35
	local Stagger = tonumber(Config.FlyStagger) or 0.05

	local Start = Origin + Vector3.new(0, tonumber(Config.SpawnHeight) or 3, 0)
	local SoundPlayed = false

	for Index = 1, Count do
		local Part, Billboard = BuildIcon(Config)

		-- Spread evenly round the node with a little jitter, so a handful reads as a scatter rather
		-- than a pile.
		local Angle = (Index / Count) * math.pi * 2 + (math.random() - 0.5) * 0.9
		local Distance = Spread * (0.55 + math.random() * 0.45)
		local FlatX = Start.X + math.cos(Angle) * Distance
		local FlatZ = Start.Z + math.sin(Angle) * Distance
		local Rest = Vector3.new(FlatX, GroundBelow(Vector3.new(FlatX, Start.Y, FlatZ), Origin.Y) + GroundOffset, FlatZ)

		Part.CFrame = CFrame.new(Start)
		Part.Parent = workspace

		local BaseSize = Billboard.Size

		task.spawn(function()
			-- Phase 1: arc out onto the ground. 4a(1-a) peaks at 1 halfway, landing exactly on Rest.
			local Elapsed = 0
			while Elapsed < PopSeconds and Part.Parent do
				Elapsed += RunService.Heartbeat:Wait()
				local Alpha = math.clamp(Elapsed / PopSeconds, 0, 1)
				local Position = Start:Lerp(Rest, Alpha) + Vector3.new(0, PopHeight * 4 * Alpha * (1 - Alpha), 0)
				Part.CFrame = CFrame.new(Position)
			end
			Part.CFrame = CFrame.new(Rest)

			-- Phase 2: sit on the ground. Each gem waits a touch longer than the last, so they leave one
			-- after another instead of as a block.
			task.wait(RestSeconds + (Index - 1) * Stagger)

			-- Phase 3: fly into the player, tracking the CURRENT root so a moving character is caught,
			-- and shrinking on the way in so it reads as absorbed.
			local From = Part.Position
			local FlyElapsed = 0
			while FlyElapsed < FlySeconds and Part.Parent do
				FlyElapsed += RunService.Heartbeat:Wait()
				local Root = GetRootPart()
				if not Root then
					break
				end
				local Alpha = math.clamp(FlyElapsed / FlySeconds, 0, 1)
				-- Eased in, so it lifts off gently and then snaps into the player.
				local Eased = Alpha * Alpha
				local Position = From:Lerp(Root.Position, Eased) + Vector3.new(0, 1.5 * math.sin(Alpha * math.pi), 0)
				Part.CFrame = CFrame.new(Position)
				local Scale = 1 - 0.55 * Eased
				Billboard.Size = UDim2.fromScale(BaseSize.X.Scale * Scale, BaseSize.Y.Scale * Scale)
			end

			-- One sound per drop, on the first gem to arrive - and that is when the count goes up.
			if not SoundPlayed then
				SoundPlayed = true
				Land()
			end

			Part:Destroy()
		end)

		-- Backstop: if the loop is ever interrupted the icon still cleans itself up.
		Debris:AddItem(Part, PopSeconds + RestSeconds + FlySeconds + Count * Stagger + 3)
	end
end

function GemDropEffect.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Resources = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Resources")
		local Remote = Resources:WaitForChild("GemDrop", 30)
		if Remote then
			Remote.OnClientEvent:Connect(function(Origin, Amount)
				GemDropEffect.Play(Origin, Amount)
			end)
		end
	end)
end

return GemDropEffect
