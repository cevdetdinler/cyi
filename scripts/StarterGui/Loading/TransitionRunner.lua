local module = {}
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Communication = ReplicatedStorage:WaitForChild("Communication")

local Camera = workspace.CurrentCamera
local Transition = script.Parent.Transition

local VF = script.Parent.ViewportFrame
local Char = VF:WaitForChild("WorldModel"):WaitForChild("Char")
local Run = Char.AnimationController:LoadAnimation(VF:WaitForChild("Animation"))

-- THE GRID IS REBUILT WHENEVER THE SCREEN CHANGES [Marc, v3.9.132: "the loading scene after the mega
-- tree cutscene is weird like it doesn't scale the whole screne properly"].
--
-- The bubbles were measured ONCE, at require time: the viewport, the cell size in PIXELS, and how many
-- cells to make. The frame they sit in is sized 1.1 of the screen in SCALE, so THAT follows the window
-- perfectly - but a fixed count of fixed-size cells inside it does not. Grow the window and the grid
-- stops reaching the edges of the very thing it exists to hide behind.
--
-- AND IT WAS MEASURED AT THE WORST POSSIBLE MOMENT. The old gate was
-- `repeat wait() until Camera.ViewportSize.Magnitude > 5` - a 4x4 window clears that - so the whole
-- grid could be built from a viewport that existed for one frame during loading and never again. That
-- is the version of this bug that needs no resizing at all to happen, which fits a wipe that is only
-- ever seen once, at the end of the Mega Tree cutscene.
--
-- THE INSET CORRECTION IS GONE TOO. This ScreenGui is IgnoreGuiInset with ScreenInsets = None, so it
-- already spans the whole window and there is nothing to correct for - but the position subtracted the
-- topbar's height anyway, lifting the grid ~36px and spending most of the frame's 5% bottom margin for
-- nothing.
Transition.Position = UDim2.fromScale(0.5, 0.5)

-- ONE TABLE FOR THE LIFETIME OF THE MODULE. Toggle closes over it, so a rebuild clears and refills it
-- rather than replacing it - a new table would leave the animation driving the bubbles it destroyed.
local Order = {}
local BuiltFor = Vector2.zero

local function Build()
	local Viewport = Camera and Camera.ViewportSize
	if not Viewport or Viewport.X < 1 or Viewport.Y < 1 then
		return
	end
	if Viewport == BuiltFor then
		return
	end
	BuiltFor = Viewport

	-- No lower bound on what counts as a real viewport, deliberately. A threshold that refused to build
	-- from a small one could refuse forever; rebuilding on every change repairs a bad first measurement
	-- on its own, and that is the more reliable of the two.
	local SizeX = Viewport.X * 1.5
	local SizeY = Viewport.Y * 1.5
	local ScaleValue = math.max(1, math.round(SizeX / 22))

	for _, Bubble in ipairs(Order) do
		Bubble:Destroy()
	end
	table.clear(Order)

	Transition.UIGridLayout.CellSize = UDim2.fromOffset(ScaleValue, ScaleValue)

	for _ = 1, math.ceil(SizeX / ScaleValue) + 3 do
		for _ = 1, math.ceil(SizeY / ScaleValue) + 3 do
			local Bubble = script.Bubble:Clone()
			Bubble.Parent = Transition
			Bubble.BackgroundTransparency = 1
			Bubble.LayoutOrder = #Order

			table.insert(Order, Bubble)
		end
	end

	-- Left exactly as authored, including sorting on an AbsolutePosition the layout has not resolved
	-- yet. It decides the ORDER the bubbles pop in and nothing about coverage, and this change is about
	-- coverage - "fixing" it here would quietly restyle the wipe Marc already signed off on.
	table.sort(Order,function(A,B)
		return (A.AbsolutePosition).Magnitude < (B.AbsolutePosition).Magnitude
	end)

	for _,v in pairs(Transition:GetChildren()) do
		if v:IsA("Frame") then
			v.LayoutOrder = table.find(Order,v)
		end
	end
end

-- NEVER MID-WIPE. Destroying and recreating the bubbles while they are covering the screen would blink
-- the world back into view, which is worse than a grid that is briefly the wrong size. Deferred to the
-- close instead.
local IsOpen = false
local RebuildWanted = false
local RebuildQueued = false

local function QueueBuild()
	if RebuildQueued then
		return
	end

	-- Coalesced: dragging a window edge fires this on nearly every frame, and each rebuild is a few
	-- hundred Instances.
	RebuildQueued = true
	task.delay(0.15, function()
		RebuildQueued = false
		if IsOpen then
			RebuildWanted = true
			return
		end
		Build()
	end)
end

repeat task.wait() until Camera and Camera.ViewportSize.Magnitude > 5
Build()

local ViewportConnection = nil

local function BindCamera()
	if ViewportConnection then
		ViewportConnection:Disconnect()
		ViewportConnection = nil
	end

	Camera = workspace.CurrentCamera
	if Camera then
		ViewportConnection = Camera:GetPropertyChangedSignal("ViewportSize"):Connect(QueueBuild)
	end
end

BindCamera()
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	BindCamera()
	QueueBuild()
end)

local Speed = 7
local Traveling = script.Parent.Traveling

local Key = tostring(math.random(1,1111111))

local function Toggle(T,Skip)
	script.Parent.Enabled = true
	IsOpen = T and true or false
	local function First()
		local C = 0
		if Skip then
			for _,v in pairs(Order) do
				v.BackgroundTransparency = 0
				v.UIScale.Scale = 1.5
			end	
		else
			
			for _,v in pairs(Order) do
				v.BackgroundTransparency = 0
				v.UIScale.Scale = T and 0 or 1.5
				TweenService:Create(v.UIScale,TweenInfo.new(.4),{Scale = T and 1.5 or 0}):Play()
				C += 1
				if C%Speed == 0 then
					game["Run Service"].Stepped:Wait()
				end
			end		
		end
		
	end

	local function Second()
		Traveling.TextTransparency = T and 1 or 0
		Traveling.Position = UDim2.fromScale(.5,T and .8 or .7)

		VF.ImageTransparency = T and 1 or 0
		VF.Position = UDim2.fromScale(.5,T and .4 or .5)

		VF:TweenPosition(UDim2.fromScale(.5,T and .5 or .4),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.4)
		TweenService:Create(VF,TweenInfo.new(.2),{ImageTransparency = T and 0 or 1}):Play()

		Traveling:TweenPosition(UDim2.fromScale(.5,T and .7 or .8),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.4)
		TweenService:Create(Traveling,TweenInfo.new(.2),{TextTransparency = T and 0 or 1}):Play()

		if T then
			Run:Play()
		else
			task.delay(1,function()
				Run:Stop()
			end)
		end
		if T then
			task.spawn(function()
				local C = 1
				while wait(.7) do
					Traveling.Text = "Traveling"
					for i = 1,C do
						Traveling.Text = Traveling.Text.."."
					end
					C+=1
					if C == 4 then
						C = 1
					end
					if Traveling.TextTransparency == 1 then break end
				end
			end)
		end
	end

	if T then First() Second() else Second() First() end
	
	task.delay(1,function()
		if not T then
			script.Parent.Enabled = false

			-- The screen changed while the wipe was covering it. Now that it is hidden, take the resize.
			if RebuildWanted then
				RebuildWanted = false
				Build()
			end
		end
	end)
end


function module.Toggle(T,Skip)
	task.spawn(function()
		Toggle(T,Skip)
	end)
end

Communication.SetTransition.Event:Connect(Toggle)


return module