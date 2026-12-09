local Format = require("apps.diskmap.helpers.Format")
local Breakdown = {}

-- A stable set of colors for named parts of the current view.
Breakdown.colors = {"systemBlue", "systemTeal", "systemPurple", "systemOrange", "systemPink", "systemGreen"}

function Breakdown.bytes(row)
	if row.state and row.state ~= "measured" then return 0 end
	return math.max(row.bytes or 0, 0)
end

function Breakdown.build(parts, scope, capacity)
	local segments, labels, bytes = {}, {}, 0
	for _, part in ipairs(parts) do
		if part.bytes > 0 then
			bytes = bytes + part.bytes
			local size = Format.size(part.bytes)
			table.insert(segments, {title = part.name, value = part.bytes, color = part.color or Breakdown.colors[#segments % #Breakdown.colors + 1],
				size = size, label = part.name .. " · " .. size})
			table.insert(labels, part.name .. " " .. size)
		end
	end
	local total = capacity or bytes
	if total <= 0 then return nil end
	return {segments = segments, total = total, accessibility = scope .. ". " .. table.concat(labels, ", ")}
end

return Breakdown
