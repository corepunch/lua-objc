local Plurals = {}

function Plurals.format(strings, noun, count)
	count = math.floor(tonumber(count) or 0)
	local form = math.abs(count) == 1 and "_one" or "_other"
	return string.format(strings[noun .. form], count)
end

return Plurals
