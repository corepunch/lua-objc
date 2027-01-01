local xml = require("ui.xml")

-- The native grid of photos behind the pages: it is told what changed and
-- builds its cells from templates when it needs them.
local GridView = {}
GridView.__index = GridView

function GridView.new(ns) return setmetatable({ns = ns}, GridView) end

function GridView:render(view, data)
	return xml.renderFile("apps/photos/views/" .. view .. ".etlua", data, self.ns)
end

local function counts(groups)
	local list = {}
	for i, group in ipairs(groups) do list[i] = #group end
	return list
end

-- `anchor` is {section, item, offset} to keep in view.
function GridView:reload(grid, groups, anchor)
	if anchor then return self.ns.reloadGrid(grid, counts(groups), table.unpack(anchor)) end
	self.ns.reloadGrid(grid, counts(groups))
end

-- New groups after the ones shown, which stay as they are.
function GridView:append(grid, groups) self.ns.appendGridSections(grid, counts(groups)) end

-- Take files out of the visible grid. The remaining groups keep their order,
-- so each old group either matches the next new one or, when `dropsEmpty`, is gone.
function GridView:remove(grid, previous, groups, dropsEmpty)
	local removed, position = {}, 1
	for i, old in ipairs(previous) do
		local kept, missing = {}, {}
		for _, m in ipairs(groups[position] or {}) do kept[m.id] = true end
		for j, m in ipairs(old) do if not kept[m.id] then missing[#missing + 1] = j end end
		if dropsEmpty and #missing == #old then removed[i] = true
		else removed[i], position = missing, position + 1 end
	end
	self.ns.removeGridItems(grid, counts(groups), removed)
end

function GridView:moving(grid) return grid.dragging or grid.decelerating or false end
function GridView:position(grid) return self.ns.gridPosition(grid) end
function GridView:largeText() return self.ns.accessibilityTextSize() end
function GridView:zoom(image) self.ns.zoomImage(image, 5) end

return GridView
