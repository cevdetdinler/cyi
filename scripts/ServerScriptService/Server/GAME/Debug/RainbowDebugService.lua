-- RainbowDebugService.luau
-- /rainbow - flags nodes on the caller's plot as rainbow so the look can be judged.
--
-- A LOOK TEST ONLY. The real system will roll 5% per node as it appears and keep a running cap; this
-- just stamps the attribute the client watches, so the paint and the colour cycle can be seen before
-- any of that is built.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RainbowNodeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("RainbowNodeConfig"))
local ResourceNodeUtils = require(Shared:WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))
local SpawnPowerupsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("SpawnPowerupsConfig"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local RainbowDebugService = {}

local IsStarted = false

local function Allowed(Player)
	if SpawnPowerupsConfig.StudioAlwaysAllowed ~= false and RunService:IsStudio() then
		return true
	end
	local List = SpawnPowerupsConfig.AllowedUserIds
	return type(List) == "table" and table.find(List, Player.UserId) ~= nil
end

local function Toggle(Player)
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(Player.Name)
	local Land = Plot and Plot:FindFirstChild("Land")
	if not Land then
		return 0
	end

	-- Already rainbow? Clear them all, so the command is its own undo and the restore path gets
	-- exercised too.
	local Existing = {}
	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("Model") and Descendant:GetAttribute("IsRainbow") then
			table.insert(Existing, Descendant)
		end
	end

	if #Existing > 0 then
		for _, Model in ipairs(Existing) do
			Model:SetAttribute("IsRainbow", nil)
		end
		return -#Existing
	end

	-- The nearest whole nodes, up to the cap - the same shape the real roll will respect.
	local Character = Player.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	local From = Root and Root.Position or Vector3.zero

	local Candidates = {}
	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("Model") and not Descendant:GetAttribute("IsGold") then
			local Name = ResourceNodeUtils.GetNodeNameFromInstance(Descendant)
			local Entry = Name and ResourceNodeUtils.GetEntry(Name)
			local State = tonumber(Descendant:GetAttribute("ResourceState")) or 0

			if Entry and State <= 0 then
				local Ok, Pivot = pcall(function()
					return Descendant:GetPivot().Position
				end)
				if Ok then
					table.insert(Candidates, { Model = Descendant, Distance = (Pivot - From).Magnitude })
				end
			end
		end
	end

	table.sort(Candidates, function(A, B)
		return A.Distance < B.Distance
	end)

	local Cap = math.max(1, math.floor(tonumber(RainbowNodeConfig.MaxAtOnce) or 12))
	local Count = 0
	for Index = 1, math.min(Cap, #Candidates) do
		Candidates[Index].Model:SetAttribute("IsRainbow", true)
		Count += 1
	end

	return Count
end

function RainbowDebugService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Remote = ReplicatedStorage:WaitForChild("Communication")
		:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("RainbowNodes")

	Remote.OnServerEvent:Connect(function(Player)
		if not Allowed(Player) then
			return
		end

		local Ok, Count = pcall(Toggle, Player)
		if not Ok then
			warn("[RainbowDebugService] " .. tostring(Count))
			return
		end

		pcall(function()
			ToastsService:SpawnNotification(
				Count >= 0 and string.format("[rainbow] %d nodes", Count)
					or string.format("[rainbow] cleared %d", -Count),
				4, nil, Player)
		end)
	end)
end

return RainbowDebugService
