-- WindmillController.luau
-- Turns windmill blades and gives each mill a quiet local hum.
--
-- Client-side and cosmetic: nothing replicates, and the server never simulates a spinning blade.
--
-- Picks up windmills on ANY plot rather than only the local player's, so a visitor sees them turning
-- too, and rescans as plots appear.
--
-- API:
--   WindmillController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local WindmillConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("WindmillConfig"))
local DetailCullConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("DetailCullConfig"))
local DetailCull = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("DetailCull"))

local WindmillController = {}

local IsStarted = false
local Mills = {}
local ScanAccumulator = 0
local CullAccumulator = 0

-- Per-Spin state that SURVIVES a rescan: the authored rest pose and the running angle.
--
-- Keyed weakly on the Spin model, so a mill destroyed with its plot drops out on its own.
--
-- This exists because Scan runs every five seconds and used to rebuild both values from scratch -
-- re-reading Rest from the model's CURRENT, already-rotated pivot and resetting Angle to 0. Reading a
-- rotated CFrame back and multiplying from it again carries rounding error each time, and after enough
-- rescans the frame drifts from orthonormal and the blades visibly skew - one section sitting slightly
-- out of line with the other. It is the same trap the comment below warns about, just on a five second
-- cadence rather than per frame.
--
-- Captured ONCE and never re-read, so every frame is Rest * rotation from a constant.
local MillState = setmetatable({}, { __mode = "k" })

-- EVERY WINDMILL MODEL ON ANY PLOT, found once and then kept current by DescendantAdded (v3.9.360,
-- live "WindmillController:169: Script timeout: exhausted allowed execution time").
--
-- Scan used to walk Plots:GetDescendants() every five seconds to FIND the mills - every part of every
-- island in the server, tens of thousands of instances on a full server of expanded islands, in one go
-- on Heartbeat. On a weak device that ran past the script timeout. The rescan still runs (it is what
-- picks up a Spin or PrimaryPart that streams in late, and a tile that moved), but it now only visits
-- the mills themselves. Pruned in Scan once a model has left Plots.
--
-- STRONG KEYS ON PURPOSE. A weak-keyed table of Instances loses its entries whenever Lua collects the
-- instance's proxy, even while the instance is still in the world - nothing else here holds a
-- windmill MODEL, so the list emptied itself and the mills stopped turning. Tested.
local KnownMills = {}

local function Consider(Instance)
	if Instance:IsA("Model") and Instance.Name == (WindmillConfig.ModelName or "Windmill") then
		KnownMills[Instance] = true
	end
end

local function AxisVector()
	local Axis = tostring(WindmillConfig.SpinAxis or "Z"):upper()
	if Axis == "X" then
		return Vector3.new(1, 0, 0)
	elseif Axis == "Y" then
		return Vector3.new(0, 1, 0)
	end
	return Vector3.new(0, 0, 1)
end

local function AttachSound(Spin)
	local Host = Spin.PrimaryPart or Spin:FindFirstChildWhichIsA("BasePart", true)
	if not Host or Host:FindFirstChild("_WindmillLoop") then
		return
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(WindmillConfig.SoundName or "Windmill", true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	local Sound = Template:Clone()
	Sound.Name = "_WindmillLoop"
	-- Looped explicitly: the asset is a 43 second clip authored unlooped, so it would play once and
	-- then leave the mill silent forever.
	Sound.Looped = true
	Sound.Volume = tonumber(WindmillConfig.SoundVolume) or 0.35
	-- Parented to a PART, not the model - a Sound on a Model plays globally with no falloff at all,
	-- which is the trap the minecart hit.
	Sound.Parent = Host
	Sound.RollOffMode = Enum.RollOffMode.InverseTapered
	Sound.RollOffMinDistance = tonumber(WindmillConfig.SoundMinDistance) or 12
	Sound.RollOffMaxDistance = tonumber(WindmillConfig.SoundMaxDistance) or 55
	Sound:Play()
end

local function Scan()
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	if not Plots then
		return
	end

	-- Rebuilt rather than appended to, so a mill destroyed with its plot drops out instead of being
	-- held as a dead reference.
	local Fresh = {}

	for Descendant in pairs(KnownMills) do
		if not Descendant:IsDescendantOf(Plots) then
			KnownMills[Descendant] = nil
		else
			local Spin = Descendant:FindFirstChild(WindmillConfig.SpinName or "Spin", true)
			if Spin and Spin:IsA("Model") and Spin.PrimaryPart then
				-- The blades sweep through the air a player stands in, and an ANCHORED part moved by
				-- PivotTo does not push gently - it resolves the overlap by ejecting whatever it
				-- intersects. That is what makes standing near a turning mill feel broken.
				--
				-- They are decoration; the mill's body still blocks.
				for _, Part in ipairs(Spin:GetDescendants()) do
					if Part:IsA("BasePart") and Part.CanCollide then
						Part.CanCollide = false
					end
				end

				local State = MillState[Spin]
				-- Re-baselined if the mill has MOVED since the pose was captured.
				--
				-- Rest is deliberately never re-read from the model's own rotated pivot, but a plot
				-- tile can be placed or replaced after the first scan - and then the blades keep
				-- turning around where the mill used to be, visibly detached from the building.
				-- Anchoring the pose to the model's PARENT instead means it follows the tile.
				local Anchor = Descendant:GetPivot()
				if State and State.Anchor then
					local Moved = (State.Anchor.Position - Anchor.Position).Magnitude > 0.05
					if Moved then
						State = nil
						MillState[Spin] = nil
					end
				end

				if not State then
					-- The resting pose, captured once for the life of this mill AT THIS POSITION.
					-- Rotating from the model's CURRENT pivot compounds floating point error and the
					-- blades wobble off axis, so this value is never read back from the model again.
					State = { Rest = Spin:GetPivot(), Angle = 0, Anchor = Anchor }
					MillState[Spin] = State
				end

				Fresh[#Fresh + 1] = {
					Spin = Spin,
					State = State,
				}
				AttachSound(Spin)
			end
		end
	end

	Mills = Fresh
end

function WindmillController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if WindmillConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local GameWorld = workspace:WaitForChild("GAME", 30)
		if not GameWorld then
			return
		end
		local Plots = GameWorld:WaitForChild("Plots", 30)
		if not Plots then
			return
		end

		-- The one full walk: everything already here. From now on DescendantAdded keeps the list.
		Plots.DescendantAdded:Connect(Consider)
		for _, Descendant in ipairs(Plots:GetDescendants()) do
			Consider(Descendant)
		end

		Scan()

		local Axis = AxisVector()
		local Speed = math.rad(tonumber(WindmillConfig.DegreesPerSecond) or 26)

		RunService.Heartbeat:Connect(function(DeltaTime)
			-- Rescanned occasionally, since plots are built as they unlock rather than all at once.
			ScanAccumulator += DeltaTime
			if ScanAccumulator >= 5 then
				ScanAccumulator = 0
				Scan()
			end

			-- THE DISTANCE IS CHECKED ON A TIMER, NOT PER FRAME. Whether a mill is near enough changes
			-- when the player walks, not sixty times a second, and this loop runs over every mill on
			-- every plot in the server.
			CullAccumulator += DeltaTime
			local Recheck = CullAccumulator >= (tonumber(DetailCullConfig.SweepSeconds) or 0.5)
			if Recheck then
				CullAccumulator = 0
			end

			for _, Mill in ipairs(Mills) do
				if Mill.Spin.Parent then
					local State = Mill.State

					-- BLADES ON AN ISLAND YOU CANNOT MAKE OUT ARE PURE COST (Marc, v3.9.31). Each turn is
					-- a PivotTo on a whole model, which moves every part in it - the most expensive thing
					-- in this loop, paid per mill per frame regardless of whether anyone can see it.
					--
					-- Hysteresis on the far edge so a mill on the boundary does not stutter in and out.
					if Recheck then
						local Radius = tonumber(DetailCullConfig.WindmillRadius) or 420
						if State.Near then
							Radius += tonumber(DetailCullConfig.Hysteresis) or 40
						end
						State.Near = DetailCull.IsNear(State.Rest.Position, Radius)
					end

					if State.Near ~= false then
						State.Angle += Speed * DeltaTime
						-- Wrapped, so the angle never grows without bound over a long session and loses
						-- precision. A full turn is identity, so this is invisible.
						if State.Angle >= math.pi * 2 then
							State.Angle -= math.pi * 2
						end
						Mill.Spin:PivotTo(State.Rest * CFrame.fromAxisAngle(Axis, State.Angle))
					end
				end
			end
		end)
	end)
end

return WindmillController
