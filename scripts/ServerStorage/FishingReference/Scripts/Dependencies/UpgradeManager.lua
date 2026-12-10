local ServerScriptService = game:GetService("ServerScriptService")
local module = {}
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local Communication = ReplicatedStorage:WaitForChild("Communication")

local ItemData = require(ReplicatedStorage.Modules.ItemData)
local UpgradeInfo = require(ReplicatedStorage.Modules.UpgradeInfo)


local Cache = {}

if RunService:IsServer() then
	local TJimStore = require(ServerScriptService.TJimStore)


	Players.PlayerAdded:Connect(function(Plr)
		local function Sync()
			local Upgrades = TJimStore.Get(Plr,"Upgrades")
			
			Cache[Plr] = {}
			
			local New = {}
			
			for i = 1,Upgrades do
				local Info = UpgradeInfo.Default[i]
				if not New[Info.Key] then
					New[Info.Key] = 0
				end
				New[Info.Key] += Info.Increase
			end
			
			Cache[Plr] = New
		end
		
		
		Sync()
		TJimStore.BindToUpdate(Plr,"Upgrades"):Connect(Sync)
	end)	
	
	function module.GetAmount(Plr,Key)
		if not Cache[Plr] then
			Cache[Plr] = {}
		end
		return Cache[Plr][Key] or 0
	end
	
	Players.PlayerRemoving:Connect(function(Plr)
		Cache[Plr] = nil
	end)
	
else
	local DataStore = require(ReplicatedStorage.Modules.Client.LocalDataStore):Get()
	local Changed = Instance.new("BindableEvent")
	module.Changed = Changed.Event

	local function Sync()
		local Upgrades = DataStore:Get("Upgrades")

		Cache = {}

		local New = {}

		local New = {}

		for i = 1,Upgrades do
			local Info = UpgradeInfo.Default[i]
			if not New[Info.Key] then
				New[Info.Key] = 0
			end
			New[Info.Key] += Info.Increase
		end
		Cache = New
		Changed:Fire(Cache)
	end
	
	Sync()
	DataStore:BindToUpdate("Upgrades"):Connect(Sync)
	
	function module.GetAmount(Key)
		return Cache[Key] or 0
	end
end


return module
