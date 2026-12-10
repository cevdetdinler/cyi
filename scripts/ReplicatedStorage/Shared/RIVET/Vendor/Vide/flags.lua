

local v1 = debug.info(1, "n") ~= "inline_test"

return {
	defaults = true,
	defer_nested_properties = true,
	batch = false,
	strict = not v1
}
