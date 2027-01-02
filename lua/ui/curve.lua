-- What `Curve` shares on both platforms: reading its series and what it shows
-- without one.
local Curve = {}

-- The series as numbers, from a table or from a template's space-separated list.
function Curve.values(data)
	local values = {}
	if type(data) == "string" then
		for word in data:gmatch("%S+") do
			table.insert(values, tonumber(word) or error("Curve: not a number: " .. word, 0))
		end
	else
		for _, value in ipairs(data or {}) do table.insert(values, value) end
	end
	return values
end

function Curve.unavailable(ns, props)
	return ns.VStack {
		fixedHeight = props.fixedHeight or props.height or 100,
		fillWidth = props.fillWidth,
		alignment = "center",
		ns.Spacer {},
		ns.Text { "Chart Unavailable", size = 15, weight = "bold", color = "secondary" },
		ns.Text { props.fallbackMessage or "There may be a problem with the server or network.",
			size = 12, color = "secondary" },
		ns.Spacer {},
	}
end

return Curve
