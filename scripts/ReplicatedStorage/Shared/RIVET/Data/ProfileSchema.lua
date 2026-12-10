-- ProfileSchema.lua
-- Normalizes player data schema input for the RIVET data layer.
--
-- API:
--   local Schema = ProfileSchema.New({
--   	Template = {
--   		Wallet = {
--   			Cash = 0,
--   			Gems = 0,
--   		},
--   		Inventory = {},
--   	},
--   	ReplicatedKeys = { "Wallet", "Inventory" },
--   	ForceSyncKeys = { "Inventory" },
--   })
--
--   Schema.Template
--   Schema.ReplicatedKeys
--   Schema.ForceSyncKeys
--   Schema:CloneTemplate() -> table
--   Schema:IsReplicated(Key) -> boolean
--   Schema:ShouldForceSync(Key) -> boolean
--
-- Notes:
--   ForceSyncKeys are automatically added into the replicated key set.
--   Replicated keys missing from the template are defaulted to 0 to match the old stack behavior.

local ProfileSchema = {}
ProfileSchema.__index = ProfileSchema

local function DeepCopy(Value)
	if type(Value) ~= "table" then
		return Value
	end

	local Copy = {}
	for Key, NestedValue in pairs(Value) do
		Copy[Key] = DeepCopy(NestedValue)
	end

	return Copy
end

local function NormalizeStringArray(Values)
	local NormalizedValues = {}
	local Lookup = {}

	if type(Values) ~= "table" then
		return NormalizedValues, Lookup
	end

	for _, Value in ipairs(Values) do
		if type(Value) == "string" and not Lookup[Value] then
			Lookup[Value] = true
			table.insert(NormalizedValues, Value)
		end
	end

	return NormalizedValues, Lookup
end

local function MergeKeyLists(PrimaryValues, PrimaryLookup, ExtraValues, ExtraLookup)
	for _, Value in ipairs(ExtraValues) do
		if not PrimaryLookup[Value] then
			PrimaryLookup[Value] = true
			table.insert(PrimaryValues, Value)
		end
	end

	for Value in pairs(ExtraLookup) do
		PrimaryLookup[Value] = true
	end
end

local function ApplyReplicatedDefaults(Template, ReplicatedLookup)
	for Key in pairs(ReplicatedLookup) do
		if Template[Key] == nil then
			Template[Key] = 0
		end
	end
end

function ProfileSchema.New(Config)
	if type(Config) ~= "table" then
		error("ProfileSchema.New requires a config table")
	end

	local Template = type(Config.Template) == "table" and DeepCopy(Config.Template) or {}
	local ReplicatedKeys, ReplicatedLookup = NormalizeStringArray(Config.ReplicatedKeys)
	local ForceSyncKeys, ForceSyncLookup = NormalizeStringArray(Config.ForceSyncKeys)

	MergeKeyLists(ReplicatedKeys, ReplicatedLookup, ForceSyncKeys, ForceSyncLookup)
	ApplyReplicatedDefaults(Template, ReplicatedLookup)

	return setmetatable({
		Template = Template,
		ReplicatedKeys = ReplicatedKeys,
		ForceSyncKeys = ForceSyncKeys,
		ReplicatedLookup = ReplicatedLookup,
		ForceSyncLookup = ForceSyncLookup,
	}, ProfileSchema)
end

function ProfileSchema:CloneTemplate()
	return DeepCopy(self.Template)
end

function ProfileSchema:IsReplicated(Key)
	return type(Key) == "string" and self.ReplicatedLookup[Key] == true
end

function ProfileSchema:ShouldForceSync(Key)
	return type(Key) == "string" and self.ForceSyncLookup[Key] == true
end

return ProfileSchema
