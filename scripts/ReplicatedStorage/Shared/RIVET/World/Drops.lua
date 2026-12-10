-- Drops.lua
-- Shared server/client pickup-drop runtime.
--
-- Server:
--   Drops.GetBestAmount(Value) -> number
--   Drops.Emit(TypeName, Amount, Value, Position, Player)
--
-- Client:
--   Requiring the module wires the pickup visuals and collection loop.
--
-- Notes:
--   This module still expects the current game-side remotes under
--   Communication.GAME.Drops and the existing drop assets in ReplicatedStorage.Storage.

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local PhysicsService = game:GetService("PhysicsService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local SoundService = game:GetService("SoundService")

local IsServer = RunService:IsServer()
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Communication = ReplicatedStorage:WaitForChild("Communication")

local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local Wallet = require(Shared:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("Wallet"))

local Drops = {}

local DropValues = {}
local GameDropsFolder = Communication:WaitForChild("GAME"):WaitForChild("Drops")
local DropRemote = GameDropsFolder:WaitForChild("Drop")
local DropTimedOutRemote = GameDropsFolder:WaitForChild("TimedOut")

local PickupSounds = {
	Cash = "WinPickup",
}

local TypesToWalletCurrencies = {
	Cash = "Cash",
}

local Icons = {
	Cash = "rbxassetid://18181551905",
}

local Colors = {
	Cash = Color3.fromRGB(255, 255, 255),
}

local function MakeHash()
	for Hash = 1, math.huge do
		if not DropValues[Hash] then
			return Hash
		end
	end
end

if IsServer then
	function Drops.GetBestAmount(Value)
		return math.round(math.clamp(Value, 0, 25))
	end

	function Drops.Emit(TypeName, Amount, Value, Position, Player)
		local Total = Value
		local Hashes = {}
		local Decrease = math.ceil(Value / Amount)

		for _ = 1, Amount do
			local Hash = MakeHash()
			local SliceValue = math.clamp(Decrease, 0, Total)
			Total -= SliceValue
			Hashes[tostring(Hash)] = SliceValue
			DropValues[Hash] = { TypeName, SliceValue, Player }
		end

		DropRemote:FireClient(Player, TypeName, Hashes, Position)
	end

	DropTimedOutRemote.OnServerEvent:Connect(function(Player, Hash)
		local Drop = DropValues[Hash]
		if Drop and Drop[3] == Player then
			DropValues[Hash] = nil
		end
	end)

	DropRemote.OnServerEvent:Connect(function(Player, Hash)
		local Drop = DropValues[Hash]
		if not Drop or Drop[3] ~= Player then
			return
		end

		DropValues[Hash] = nil
		Wallet.IncrementCurrency(Player, TypesToWalletCurrencies[Drop[1]], Drop[2])
	end)
else
	local LocalPlayer = Players.LocalPlayer
	local ActiveDrops = {}
	local GainDisplays = {}
	local Streaks = {}
	local SphereTemplate = ReplicatedStorage:WaitForChild("Storage"):WaitForChild("Sphere")
	local DropGainTemplate = ReplicatedStorage:WaitForChild("Storage"):WaitForChild("DropGain")

	local function SpawnDrop(TypeName, Hash, Position, SliceValue)
		local Drop = SphereTemplate:Clone()
		Drop.Name = tostring(Hash)
		Drop.Position = Position
		local Shootout = CFrame.new(Position) * CFrame.Angles(0, math.rad(math.random(0, 360)), 0)
		PhysicsService:SetPartCollisionGroup(Drop, "Drops")
		Drop.Parent = workspace.Drops
		Drop.Anchored = false
		Drop.AssemblyLinearVelocity = (Shootout.LookVector * math.random(7, 15)) + Vector3.new(0, math.random(25, 35), 0)
		Drop:SetAttribute("Type", TypeName)
		Drop:SetAttribute("Value", SliceValue)
		Drop.BillboardGui.Icon.Image = Icons[TypeName]

		task.delay(0.4, function()
			Drop.Trail.Enabled = false
			table.insert(ActiveDrops, {
				Type = TypeName,
				Part = Drop,
				Value = SliceValue,
				Hashes = { Hash },
				Start = tick(),
			})
		end)
	end

	DropRemote.OnClientEvent:Connect(function(TypeName, Hashes, Position)
		for Hash, SliceValue in pairs(Hashes) do
			SpawnDrop(TypeName, tonumber(Hash), Position, SliceValue)
			RunService.Heartbeat:Wait()
		end
	end)

	RunService.RenderStepped:Connect(function()
		local RootPart = LocalPlayer.Character and LocalPlayer.Character.PrimaryPart
		if not RootPart then
			return
		end

		for Index = #ActiveDrops, 1, -1 do
			local Data = ActiveDrops[Index]
			local Drop = Data.Part

			if tick() - Data.Start >= 60 then
				for _, Hash in ipairs(Data.Hashes) do
					DropTimedOutRemote:FireServer(Hash)
				end
				table.remove(ActiveDrops, Index)
				Drop:Destroy()
				continue
			end

			local BodyPosition = Drop.BodyPosition
			local Unit = (RootPart.Position - BodyPosition.Position).Unit
			BodyPosition.P = 100000

			if (RootPart.Position - Drop.Position).Magnitude < 50 then
				BodyPosition.Position += Unit
				if BodyPosition.MaxForce == Vector3.new() then
					BodyPosition.MaxForce = Vector3.new(40000, 40000, 40000)
					BodyPosition.Position = Drop.Position
				end
			end

			if (RootPart.Position - Drop.Position).Magnitude < 2 then
				for _, Hash in ipairs(Data.Hashes) do
					DropRemote:FireServer(Hash)
				end
				table.remove(ActiveDrops, Index)
				Drop:Destroy()

				local TypeName = Data.Type
				if not Streaks[TypeName] then
					Streaks[TypeName] = {
						Last = tick(),
						Value = 0,
					}
				end

				if tick() - Streaks[TypeName].Last > 1.5 then
					Streaks[TypeName].Value = 0
				end

				Streaks[TypeName].Last = tick()
				Streaks[TypeName].Value += 1

				local DropPickupFolder = SoundService:FindFirstChild("SFX") and SoundService.SFX:FindFirstChild("DropPickups")
				local PickupTemplate = DropPickupFolder and DropPickupFolder:FindFirstChild(PickupSounds[TypeName])
				if PickupTemplate then
					local Sound = PickupTemplate:Clone()
					Sound.Parent = RootPart
					Debris:AddItem(Sound, Sound.TimeLength)
					Sound:Play()
				end

				if not GainDisplays[TypeName] then
					local Gain = DropGainTemplate:Clone()
					Gain.Parent = workspace
					GainDisplays[TypeName] = {
						Model = Gain,
						Value = 0,
					}
				end

				local GainData = GainDisplays[TypeName]
				GainData.Model.Position = RootPart.Position
				GainData.Value += Data.Value

				local Header = GainData.Model.Header.CanvasGroup
				Header.Count.TextColor3 = Colors[TypeName]
				Header.ImageLabel.Image = Icons[TypeName]
				Header.Count.Text = ValueFormatUtils.ConvertNumber(GainData.Value)
				Header.GroupTransparency = 0
				TweenService:Create(Header, TweenInfo.new(2), { GroupTransparency = 1 }):Play()

				local SnapshotValue = GainData.Value
				task.delay(2, function()
					if GainDisplays[TypeName] and SnapshotValue == GainDisplays[TypeName].Value then
						GainDisplays[TypeName].Model:Destroy()
						GainDisplays[TypeName] = nil
					end
				end)
			end
		end
	end)
end

return Drops
