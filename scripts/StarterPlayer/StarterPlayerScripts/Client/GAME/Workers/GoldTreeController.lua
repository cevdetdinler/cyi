-- GoldTreeController.luau
-- Paints a tree gold when the farmer has blessed it, and puts it back when the gold is spent.
--
-- Driven off an IsGold attribute the server stamps, so every player sees the same gilded trees and a
-- client cannot paint its own.
--
-- The look is taken from Assets.GAME.GoldTree: colour, material, highlight, sparkles and light. The
-- meshes are NOT swapped - the tree keeps its own geometry and is repainted in place, which means it
-- works for any node type without a gold variant needing to exist.
--
-- API:
--   GoldTreeController.Start()

local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
-- Shared, not client RIVET. Matches how ItemSpawnController and PowerController resolve it.
-- Burst effects have to ask for themselves - Emit fires even when Enabled is false - and they ask
-- HERE rather than PlayerSettings, because POTATO MODE forces Particles off without writing it.
local SettingsApplyController = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("SettingsApplyController"))
local GoldFarmerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("GoldFarmerConfig"))
-- Needed for the node tag list, so the watchers do not depend on what has replicated yet.
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))

local GoldTreeController = {}

local IsStarted = false
local Painted = {}

-- The authored reference. Found once and cached: it lives in the workspace, so a lookup per painted
-- part would be a lot of traversal for something that never moves.
local ReferenceTree = nil
local function GetReferenceTree()
	if ReferenceTree and ReferenceTree.Parent then
		return ReferenceTree
	end

	-- ReplicatedStorage, NOT the workspace.
	--
	-- StreamingEnabled is on, so a workspace model outside the streaming radius reaches the client
	-- with NO PARTS. The reference was empty at runtime and every name lookup missed - which is why
	-- gilded trees had no effects at all, however correct the copying code was.
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	ReferenceTree = GameAssets and GameAssets:FindFirstChild("GoldTreeReference")
	return ReferenceTree
end

-- THE REFERENCE PART THAT CARRIES THE EFFECTS - its trunk.
--
-- Found by counting effects rather than by name, so renaming the reference's mesh cannot silently
-- switch the gilding off.
local function GetEffectPart(Reference)
	local Best, BestCount = nil, 0
	for _, Descendant in ipairs(Reference:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			local Count = 0
			for _, Effect in ipairs(Descendant:GetChildren()) do
				if Effect:IsA("Attachment") or Effect:IsA("ParticleEmitter")
					or Effect:IsA("Beam") or Effect:IsA("Light")
				then
					Count += 1
				end
			end
			if Count > BestCount then
				Best, BestCount = Descendant, Count
			end
		end
	end
	return Best
end

-- THE PART TO HANG THEM ON when the model shares no part names with the reference.
--
-- The reference is a cedar, so only the standard Tree matches it by name. Bamboo, palms, cacti and
-- rocks are all authored by different hands with different mesh names, and every one of them was
-- getting NO effects at all - no sparkles, no light, and the beam destroyed outright because its
-- attachments could not be rewired.
--
-- Tallest part wins, ignoring the Holder, because that is the trunk on a tree and the body on a rock -
-- either way it is the thing the effect should sit on.
local function PickEffectTarget(Model)
	local Best, BestHeight = nil, 0
	for _, Descendant in ipairs(Model:GetDescendants()) do
		if Descendant:IsA("BasePart") and Descendant.Name ~= "Holder" then
			if Descendant.Size.Y > BestHeight then
				Best, BestHeight = Descendant, Descendant.Size.Y
			end
		end
	end
	return Best
end

-- Destroys the effects a paint added, without touching the saved properties.
--
-- Used when REPAINTING for a new stage: the old parts are gone so their colours are irrelevant, but
-- the attachments, emitters and beams parented to them are not always gone with them - and anything
-- left behind survives onto the regrown tree.
-- A one-shot burst where the tree turns.
--
-- The chop VFX recoloured gold: the same effect the world already uses for wood, so it fits
-- without a new asset. Emitted rather than enabled, so it is a burst and not a stream.
local function FlashBurst(Model)
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	-- Searched recursively from Assets.GAME: the chop VFX is not directly under FX_Assets, and a
	-- shallow lookup missed it entirely - the burst simply never played.
	local Template = GameAssets and GameAssets:FindFirstChild(GoldFarmerConfig.FlashVfxName or "", true)
	if not Template then
		return
	end

	local Ok, Pivot = pcall(function()
		return Model:GetPivot()
	end)
	if not Ok then
		return
	end

	local Burst = Template:Clone()
	if Burst:IsA("BasePart") then
		Burst.Anchored = true
		Burst.CanCollide = false
		Burst.CanQuery = false
		Burst.Transparency = 1
		Burst.CFrame = CFrame.new(Pivot.Position)
	end

	local Longest = 0
	for _, Descendant in ipairs(Burst:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			-- Recoloured to the gold, so it is clearly this effect rather than a normal chop.
			Descendant.Color = ColorSequence.new(GoldFarmerConfig.GoldColor)
			Descendant.Enabled = false
			-- ASKED FOR EXPLICITLY: Emit fires even with Enabled false, so ParticleController's watcher
			-- cannot gate a burst from outside. See the note there.
			if SettingsApplyController.GetSetting("Particles") ~= false then
				Descendant:Emit(tonumber(GoldFarmerConfig.FlashVfxCount) or 24)
			end
			Longest = math.max(Longest, Descendant.Lifetime.Max)
		end
	end

	Burst.Parent = workspace
	Debris:AddItem(Burst, Longest + 0.5)
end

local function DiscardEffects(Model)
	local Saved = Painted[Model]
	if not Saved then
		return
	end

	for _, Added in ipairs(Saved.Added or {}) do
		if Added.Parent then
			Added:Destroy()
		end
	end
	Saved.Added = {}

	-- Surfaces go back first: they belong to parts that may well have survived the swap.
	for Surface, Part in pairs(Saved.Surfaces or {}) do
		if Part.Parent then
			Surface.Parent = Part
		end
	end
	Saved.Surfaces = {}

	-- THE SAVED PROPERTIES STAY. This used to drop the whole record, so the repaint that follows
	-- treated whatever it found as the original - and on the authored full-tree parts, which are only
	-- HIDDEN by a stage swap rather than destroyed, what it found was gold. Restore then put gold back
	-- at the stump and the tree regrew permanently gilded: MEASURED on 0,3.Tree1, bark and leaves both
	-- sitting at the gold colour with IsGold already cleared.
end

local function Restore(Model)
	local Saved = Painted[Model]
	if not Saved then
		return
	end
	Painted[Model] = nil

	-- Every original property put back exactly, rather than assumed. Two trees of the same species can
	-- differ, and guessing a default would slowly drift the plot away from how it was authored.
	for Part, Original in pairs(Saved.Parts) do
		if Part.Parent then
			Part.Color = Original.Color
			Part.Material = Original.Material
			if Part:IsA("MeshPart") then
				Part.TextureID = Original.TextureID
			end
		end
	end

	-- Surfaces re-parented rather than recreated, so the original asset comes back untouched.
	for Surface, Part in pairs(Saved.Surfaces or {}) do
		if Part.Parent then
			Surface.Parent = Part
		end
	end

	for _, Instance2 in ipairs(Saved.Added) do
		if Instance2.Parent then
			Instance2:Destroy()
		end
	end
end

local Painting = {}

local function Paint(Model, Flash)
	-- Guarded against RE-ENTRY: parenting an effect fires signals that can lead back here mid-paint.
	--
	-- REPEATS ARE ALLOWED, and are how a stage swap gets gilded. What made them unsafe before was
	-- saving the originals fresh each time; each part now records its original ONCE (below) and keeps
	-- it until Restore, so painting an already-gold part cannot make gold the colour to go back to.
	if Painting[Model] then
		return
	end
	Painting[Model] = true

	local Saved = Painted[Model] or { Parts = {}, Added = {}, Surfaces = {} }
	Painted[Model] = Saved

	for _, Descendant in ipairs(Model:GetDescendants()) do
		if Descendant:IsA("BasePart") and Descendant.Name ~= "Holder" then
			if Saved.Parts[Descendant] == nil then
				Saved.Parts[Descendant] = {
					Color = Descendant.Color,
					Material = Descendant.Material,
					TextureID = Descendant:IsA("MeshPart") and Descendant.TextureID or nil,
				}
			end

			Descendant.Material = GoldFarmerConfig.GoldMaterial

			-- Flashed rather than assigned. The material and texture changes still happen instantly -
			-- only the COLOUR is animated, since that is the part the eye follows.
			--
			-- Skipped when Flash is false, which is how a repaint mid-chop avoids re-flashing a tree
			-- that is already gold.
			if Flash then
				TweenService:Create(Descendant, TweenInfo.new(
					tonumber(GoldFarmerConfig.FlashInSeconds) or 0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
				), { Color = GoldFarmerConfig.FlashColor }):Play()

				task.delay(tonumber(GoldFarmerConfig.FlashInSeconds) or 0.12, function()
					if Descendant.Parent then
						TweenService:Create(Descendant, TweenInfo.new(
							tonumber(GoldFarmerConfig.FlashOutSeconds) or 0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out
						), { Color = GoldFarmerConfig.GoldColor }):Play()
					end
				end)
			else
				Descendant.Color = GoldFarmerConfig.GoldColor
			end

			-- The reference has no textures, and bark showing through gold paint reads as dirt.
			if GoldFarmerConfig.ClearTextures and Descendant:IsA("MeshPart") then
				Descendant.TextureID = ""
			end

			-- A SurfaceAppearance OVERRIDES Color entirely, so a tree carrying one stayed bark
			-- coloured however gold it was painted. It is a child instance rather than a property,
			-- so it is parked aside and put back rather than cleared.
			if GoldFarmerConfig.ClearSurfaceAppearance then
				local Surface = Descendant:FindFirstChildOfClass("SurfaceAppearance")
				if Surface then
					Saved.Surfaces[Surface] = Descendant
					Surface.Parent = nil
				end
			end
		end
	end

	-- Effects copied from REFERENCE_TREE.
	--
	-- The reference authors its attachments with exact positions and rotations on the trunk mesh - an
	-- emitter at the base, a beam, a spotlight. Cloning the attachment wholesale preserves all of that,
	-- where rebuilding it from config would not.
	--
	-- Matched by NAME where the model shares part names with the reference, which gives each growth
	-- stage whatever the reference has for its own geometry. Where it shares none - every node that is
	-- not the standard cedar - it falls back to the tallest part and scales. See below.
	local Reference = GetReferenceTree()
	if Reference then
		-- WHICH PARTS GET THE EFFECTS.
		--
		-- By name where the model shares names with the reference - that is the standard Tree, and
		-- matching by name gives each growth stage the attachments authored for its own geometry.
		--
		-- Everything else - bamboo, palms, cacti, rocks - shares no names with a cedar, so it falls back
		-- to the tallest part and the effects are SCALED to it. Without this those types were gilded
		-- gold but completely inert.
		local Jobs = {}

		for _, Descendant in ipairs(Model:GetDescendants()) do
			if Descendant:IsA("BasePart") then
				local Source = Reference:FindFirstChild(Descendant.Name, true)
				if Source and Source:IsA("BasePart") then
					table.insert(Jobs, { Target = Descendant, Source = Source, Scale = Vector3.one })
				end
			end
		end

		if #Jobs == 0 then
			local Source = GetEffectPart(Reference)
			local Target = PickEffectTarget(Model)
			if Source and Target then
				-- Component-wise, so a tall thin bamboo stretches the beam up its length instead of
				-- burying it at the base or floating it above the top.
				local Scale = Vector3.new(
					Source.Size.X > 0 and (Target.Size.X / Source.Size.X) or 1,
					Source.Size.Y > 0 and (Target.Size.Y / Source.Size.Y) or 1,
					Source.Size.Z > 0 and (Target.Size.Z / Source.Size.Z) or 1
				)
				table.insert(Jobs, { Target = Target, Source = Source, Scale = Scale })
			end
		end

		for _, Job in ipairs(Jobs) do
			local Descendant, Source, Scale = Job.Target, Job.Source, Job.Scale

			-- Attachments first, keyed by their authored POSITION.
			--
			-- A Beam points at Attachment0 and Attachment1 by reference, so a cloned beam still points
			-- at the REFERENCE tree's attachments - it would draw between the original and nothing, or
			-- not at all. The map lets each beam be rewired to the copies.
			--
			-- Keyed by the ORIGINAL position, not the scaled one, because that is what the beam's
			-- Attachment0/1 still point at when we come to look them up.
			local Map = {}

			for _, Effect in ipairs(Source:GetChildren()) do
				if Effect:IsA("Attachment") then
					local Copy = Effect:Clone()
					Copy.Name = "_Gold" .. Effect.Name
					Copy.Position = Effect.Position * Scale
					Copy.Parent = Descendant
					Map[tostring(Effect.Position)] = Copy
					Saved.Added[#Saved.Added + 1] = Copy
				end
			end

			for _, Effect in ipairs(Source:GetChildren()) do
				if Effect:IsA("ParticleEmitter") or Effect:IsA("Light") then
					local Copy = Effect:Clone()
					Copy.Name = "_Gold" .. Effect.Name
					Copy.Parent = Descendant
					Saved.Added[#Saved.Added + 1] = Copy

				elseif Effect:IsA("Beam") then
					local Copy = Effect:Clone()
					Copy.Name = "_Gold" .. Effect.Name

					-- Rewired to the copies, or the beam is dropped rather than left drawing across
					-- the map to the reference tree.
					local A0 = Effect.Attachment0 and Map[tostring(Effect.Attachment0.Position)]
					local A1 = Effect.Attachment1 and Map[tostring(Effect.Attachment1.Position)]

					if A0 and A1 then
						Copy.Attachment0 = A0
						Copy.Attachment1 = A1
						Copy.Parent = Descendant
						Saved.Added[#Saved.Added + 1] = Copy
					else
						Copy:Destroy()
					end
				end
			end
		end
	end

	Painting[Model] = nil
end

-- The names of every part in the model, as one comparable string. A stage swap changes it; nothing
-- else about a gilded tree does.
local function Fingerprint(Model)
	local Names = {}
	for _, Descendant in ipairs(Model:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Names[#Names + 1] = Descendant.Name
		end
	end
	table.sort(Names)
	return table.concat(Names, "|")
end

-- One watcher per model, newest wins. Chops arrive faster than the window below is long.
local Watching = {}

-- Keeps the paint on the tree across a stage swap.
--
-- IT PAINTS WHAT IS THERE NOW, then again if the geometry changes within the next two seconds.
--
-- It used to snapshot the parts once and wait for that snapshot to CHANGE, which assumed the swap had
-- not happened yet. Usually it already has: AnimateHit only defers the swap while it aligns to a LOCAL
-- swing, so a worker's hit, another player's hit, or a reply slower than ImpactAlignSeconds all swap
-- the model in the same frame the attribute changes. MEASURED on 0,3.Tree1: the new trunk stood in its
-- default grey for 2.02s - the full deadline - before the repaint fell out of the loop. That is the
-- gilded tree "turning back into a normal tree" while you are still chopping it.
--
-- Sampled at 10Hz rather than every frame. The old loop walked every descendant of every gilded tree
-- once per FRAME for two seconds after each state change - regrow steps included, since a gilded tree
-- fires those too - which is a lot of traversal on an island the farmer has been working through.
local function RepaintForGeometry(Model)
	local Token = (Watching[Model] or 0) + 1
	Watching[Model] = Token

	task.spawn(function()
		local LastPainted = nil
		local Deadline = os.clock() + 2

		while os.clock() < Deadline do
			if not Model.Parent or Watching[Model] ~= Token or not Model:GetAttribute("IsGold") then
				return
			end

			local Current = Fingerprint(Model)
			if Current ~= LastPainted then
				LastPainted = Current
				-- The PREVIOUS stage's effects go first. Dropping the record instead leaked them: each
				-- stage added a fresh set while the old ones stayed on whatever parts survived, and
				-- Restore at the stump only ever cleaned up the last batch. That is the debris left
				-- behind on a regrown tree.
				DiscardEffects(Model)
				-- No flash on a stage repaint: it is already gold, and re-flashing every chop would turn
				-- a nice moment into a strobe.
				Paint(Model, false)
			end

			task.wait(0.1)
		end

		if Watching[Model] == Token then
			Watching[Model] = nil
		end
	end)
end

-- THE GOLD HAS TO SURVIVE THE FELLING HIT.
--
-- The server clears IsGold BEFORE it moves ResourceState, and that order is deliberate: it is what
-- stops the repaint watcher above gilding the stump. But AnimateHit then holds the model swap for
-- ImpactAlignSeconds (0.18) so the reaction lands on the swing's contact frame - so restoring the
-- instant the attribute clears repaints the tree back to bark, holds it there for that fifth of a
-- second, and only then drops the stump in. What the player sees is a flash of the ordinary tree
-- between the gold one and the stump, on every gilded tree they fell.
--
-- Held until the geometry actually changes instead, so the last thing on screen before the stump is
-- still gold. The stump itself is a fresh clone of the template and was never painted, so it comes in
-- at its normal colour with nothing to undo.
local function RestoreWhenSwapped(Model)
	local Saved = Painted[Model]
	if not Saved then
		return
	end

	-- ALREADY SWAPPED? Restore now and do not wait.
	--
	-- The wait below exists ONLY because AnimateHit defers the swap for the LOCAL player's swing. A tree
	-- felled by a WORKER - or by another player - has no local swing to align to, so the geometry has
	-- already changed by the time the attribute clears. The loop then waits for a change that has been
	-- and gone, spins out its deadline, and in the meantime RepaintForGeometry can take the shared token
	-- and make it return without restoring at all.
	--
	-- That is the gold stump with effects still on it: painted by the repaint watcher as the stump
	-- arrived, then never cleaned up because the restore was waiting for something already past.
	--
	-- Detected by asking whether the parts that were PAINTED are still in the model, which needs no
	-- extra state and cannot go stale.
	local StillPresent = false
	for Part in pairs(Saved.Parts or {}) do
		if Part:IsDescendantOf(Model) then
			StillPresent = true
			break
		end
	end
	if not StillPresent then
		Watching[Model] = nil
		Restore(Model)
		return
	end

	-- Shares the token with RepaintForGeometry, so the two can never both be waiting on one model.
	local Token = (Watching[Model] or 0) + 1
	Watching[Model] = Token

	task.spawn(function()
		local Before = Fingerprint(Model)
		-- Every FRAME, unlike the repaint's 10Hz: this runs once per felling rather than continuously,
		-- and a frame of bark is exactly the artefact being fixed.
		--
		-- The deadline is the backstop for a clear that is NOT a fell - nothing does that today, but
		-- leaving a tree gold forever would be a worse failure than restoring it a beat late.
		local Deadline = os.clock() + 1.5

		while os.clock() < Deadline do
			if not Model.Parent then
				return
			end

			-- Gilded again while waiting. The paint it already carries is the right one, so there is
			-- nothing to restore and undoing it here would strip a tree that is currently gold.
			if Model:GetAttribute("IsGold") then
				return
			end

			if Fingerprint(Model) ~= Before then
				break
			end

			task.wait()
		end

		if Watching[Model] == Token then
			Watching[Model] = nil
		end
		-- Restored WHATEVER happened above, including when the token was taken. Returning early there
		-- left the paint on a tree that is no longer gold, which is the whole failure this function
		-- exists to prevent - and the repaint that took the token bails immediately anyway, because
		-- IsGold is already false by the time either of them runs.
		Restore(Model)
	end)
end

local function Watch(Model)
	local function Apply()
		if Model:GetAttribute("IsGold") then
			Paint(Model, true)
			FlashBurst(Model)
		else
			RestoreWhenSwapped(Model)
		end
	end

	Model:GetAttributeChangedSignal("IsGold"):Connect(Apply)

	-- PAINTED IMMEDIATELY IF IT IS ALREADY GOLD.
	--
	-- The signal above only fires on a CHANGE, and a tree the farmer gilded before this watcher attached
	-- never changes again - it was already true. So it sat ungilded until something else forced a
	-- repaint, and the first chop did exactly that through ResourceState. That is the tree that "turns
	-- gold once you hit it".
	--
	-- Hits every tree gilded before the client finished starting, and every tree that streams in already
	-- gilded - which on a busy island is most of them.
	--
	-- Deferred so the model's parts exist: Watch runs from a CollectionService tag, which fires as the
	-- model is tagged rather than once it is populated, and painting an empty model does nothing.
	-- NO LONGER THE ONLY DEFENCE. One deferred frame is enough for a model that is already populated,
	-- and not enough for one whose parts are still arriving - see the DescendantAdded watch below,
	-- which catches every later arrival.
	if Model:GetAttribute("IsGold") then
		task.defer(function()
			if Model.Parent and Model:GetAttribute("IsGold") then
				Paint(Model, false)
			end
		end)
	end

	-- A node swaps its whole visual model as it is chopped, so the paint has to follow it through
	-- every stage.
	--
	-- Driven off ResourceState rather than ChildAdded. ChildAdded fires when the new model is
	-- PARENTED, but its parts arrive after that - so a repaint triggered there ran against an empty
	-- model and did nothing, which is why the trunk stages came out ungilded.
	--
	-- ResourceState changes once the swap is complete, and it is the same signal every other visual
	-- system on a node already watches.
	Model:GetAttributeChangedSignal("ResourceState"):Connect(function()
		if not Model.Parent or not Model:GetAttribute("IsGold") then
			return
		end

		RepaintForGeometry(Model)
	end)

	-- PARTS THAT ARRIVE AFTER THE PAINT.
	--
	-- StreamingEnabled is on, so a tree's Model stays on the client while its PARTS come and go with
	-- the streaming radius. Painting is a client-side property write on those parts, and it happens
	-- exactly once - at the moment IsGold changes. Gild a tree the player is not standing near and the
	-- paint lands on a model with no geometry at all: nothing to colour, nothing to hang the aura on.
	-- When they walk back the parts return in their authored bark, and NOTHING repaints them, because
	-- neither IsGold nor ResourceState has changed since.
	--
	-- MEASURED: six trees gilded while streamed out came back with every part its original colour and
	-- zero aura instances. The first chop moved ResourceState, the repaint watcher fired, and they
	-- turned gold - which is precisely "it returns to gold when hit once".
	--
	-- Filtered to BasePart, which is what makes this safe. Paint parents ATTACHMENTS, EMITTERS, BEAMS
	-- and LIGHTS onto the model; an unfiltered ChildAdded backstop fed straight back into Paint, eighty
	-- deep before Roblox cut it off, and nothing ever turned gold. Painting never adds a BasePart, so
	-- this cannot feed itself.
	--
	-- Routed through RepaintForGeometry rather than calling Paint directly: it already discards the
	-- previous stage's effects before repainting, which is what stops them leaking onto the next one,
	-- and its token debounces the burst of arrivals a streaming-in model produces into one pass.
	Model.DescendantAdded:Connect(function(Descendant)
		if not Descendant:IsA("BasePart") then
			return
		end
		if not Model:GetAttribute("IsGold") then
			return
		end

		RepaintForGeometry(Model)
	end)

	Model.AncestryChanged:Connect(function(_, Parent)
		if not Parent then
			Watching[Model] = nil
			-- Only the RECORD is dropped here. The model is gone and takes its effects with it, so
			-- destroying them individually would be work for nothing - and touching a destroyed
			-- instance's children is asking for trouble.
			Painted[Model] = nil
		end
	end)

	Apply()
end

function GoldTreeController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if GoldFarmerConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local Prefix = ResourceNodeCatalog.Settings.TagPrefix or "ResourceNode_"

		-- TAGS COME FROM THE CATALOG, not from CollectionService:GetAllTags().
		--
		-- GetAllTags only returns tags that EXIST at the moment it is called, and this runs once at
		-- startup. If the plot had not replicated yet - which is a race, not a rule - the list came back
		-- without any ResourceNode_ tags, the loop body never ran, and NO GetInstanceAddedSignal was ever
		-- connected. Nothing was watched, so nothing gilded for that whole session.
		--
		-- That is exactly why it failed "sometimes": it depended entirely on whether the client won or
		-- lost the race against its own plot loading.
		--
		-- The catalog knows every node name up front, so the connections are made regardless of what has
		-- streamed in, and a node type that appears later is still caught.
		local Tags = {}
		for NodeName in pairs(ResourceNodeCatalog.Nodes) do
			table.insert(Tags, Prefix .. NodeName)
		end

		-- Anything already tagged with a prefix the catalog does not know about is still picked up, so a
		-- hand-placed or legacy tag is not silently ignored.
		for _, Tag in ipairs(CollectionService:GetAllTags()) do
			if Tag:sub(1, #Prefix) == Prefix and not table.find(Tags, Tag) then
				table.insert(Tags, Tag)
			end
		end

		for _, Tag in ipairs(Tags) do
			for _, Model in ipairs(CollectionService:GetTagged(Tag)) do
				if Model:IsA("Model") then
					Watch(Model)
				end
			end

			CollectionService:GetInstanceAddedSignal(Tag):Connect(function(Model)
				if Model:IsA("Model") then
					Watch(Model)
				end
			end)
		end
	end)
end

return GoldTreeController
