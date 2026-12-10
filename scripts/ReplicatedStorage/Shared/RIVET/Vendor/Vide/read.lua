

return function(p1) --[[ read ]] -- line: 1
	if type(p1) == "function" then
		return (p1())
	end

	return p1
end
