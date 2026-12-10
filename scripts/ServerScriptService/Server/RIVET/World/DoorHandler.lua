local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Communication = ReplicatedStorage:WaitForChild("Communication")
local GameDoorsFolder = Communication:WaitForChild("GAME"):WaitForChild("Doors")
local UseDoorRemote = GameDoorsFolder:WaitForChild("UseDoor")
local UseOpenableRemote = GameDoorsFolder:WaitForChild("UseOpenable")

local function SetDoor(Door, Rot)
	if not Door or not Door:FindFirstChild("Main") then return end
	Door.Main.CanCollide = false
	local NewCF = CFrame.new(0, 0, -4.6) * CFrame.Angles(0, math.rad(Rot), 0)
	UseDoorRemote:FireAllClients(Door, NewCF)
	task.wait(0.5)
	Door.Main.CanCollide = true
end

local function UseOpenable(Door, Rot)
	if not Door or not Door:FindFirstChild("Main") then return end
	UseOpenableRemote:FireAllClients(Door, Rot)
end

local function OpenDoor(Door, FromPosition)
	if not Door or not Door:FindFirstChild("Main") then return end
	local Open = Door:GetAttribute("Open") or false
	local New = not Open
	Door:SetAttribute("Open", New)
	if Door:FindFirstChild("Rot") and Door.Rot.Value then
		if not New then
			UseOpenable(Door, CFrame.new())
		else
			UseOpenable(Door, Door.Rot.Value)
		end
	else
		if not New then
			SetDoor(Door, 0)
		else
			local Main = Door.Main
			local M1 = (FromPosition - Main.Position + Main.CFrame.RightVector).Magnitude
			local M2 = (FromPosition - Main.Position - Main.CFrame.RightVector).Magnitude
			if M1 > M2 then
				SetDoor(Door, 90)
			else
				SetDoor(Door, -90)
			end
		end
	end
end

return {
	SetDoor = SetDoor,
	UseOpenable = UseOpenable,
	OpenDoor = OpenDoor,
}
