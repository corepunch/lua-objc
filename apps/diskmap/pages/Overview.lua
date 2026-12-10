local Model = require("data.model")
local Categories = require("apps.diskmap.models.Categories")
local Items = require("apps.diskmap.models.Items")
local Format = require("apps.diskmap.helpers.Format")
local Breakdown = require("apps.diskmap.helpers.Breakdown")

-- The front page: the disk as one bar with a segment per source, the
-- number that can go now, and the sources ranked by what they hold. Every
-- number here is a sum over the rows the category pages list; nothing is
-- measured for this page alone.
local routes = {}
local Overview = {view = "pages/Overview", queries = {}}
routes.overview = Overview

function Overview:init() self.rows = self:flow("Rows") end

-- Draw whole-disk used and available amounts even when APFS lets measured
-- source totals overlap. Only the source subdivisions are scaled in that case.
function Overview:breakdown(state)
	local parts, measured = {}, 0
	for _, category in ipairs(Categories:ranked()) do
		local bytes = 0
		for _, row in ipairs(category:items()) do bytes = bytes + Breakdown.bytes(row) end
		if bytes > 0 then
			measured = measured + bytes
			table.insert(parts, {bytes = bytes, color = category.color, name = category.title})
		end
	end
	local capacity = state.capacity
	if not (capacity and capacity.total and capacity.total > 0 and capacity.available) then
		local bar = Breakdown.build(parts, "Measured sources")
		if bar then bar.showValues = false end
		return bar, measured
	end
	local total = capacity.total
	local free = math.min(math.max(capacity.available, 0), total)
	local used = total - free
	if measured > used then
		for _, part in ipairs(parts) do part.bytes = part.bytes * used / measured end
	end
	table.insert(parts, {bytes = math.max(used - measured, 0), color = "tertiaryLabel", name = "Other used"})
	table.insert(parts, {bytes = free, color = "quaternaryLabel", name = "Free"})
	local bar = Breakdown.build(parts, "Whole disk", total)
	bar.showValues = false
	return bar, total, free
end

function Overview:data(state)
	local bar, total, free = self:breakdown(state)
	local safe, denied = 0, 0
	for _, row in ipairs(Items:all()) do
		if Items.safeToQueue(row) then safe = safe + Breakdown.bytes(row) end
		if row.state == "denied" then denied = denied + 1 end
	end
	local categories = {}
	for _, category in ipairs(Categories:ranked()) do
		local bytes, safeBytes = category:totals()
		local count = #category:items()
		local pending = Model.db.scan.pending[category.id] == true
		table.insert(categories, {id = category.id, name = category.title, icon = category.icon, color = category.color,
			subtitle = category.summary, size = pending and "Measuring…" or (count == 0 and "Nothing found" or Format.size(bytes)),
			safe = safeBytes > 0 and (Format.size(safeBytes) .. " safe") or "", calculating = pending,
			relative = total > 0 and bytes / total or 0, bytes = bytes})
	end
	local measuring = Model.db.scan.running
	local facts = {}
	if free then table.insert(facts, Format.size(free) .. " free of " .. Format.size(total))
	elseif total > 0 then table.insert(facts, Format.size(total) .. " measured") end
	if safe > 0 then table.insert(facts, Format.size(safe) .. " safe to queue") end
	if measuring then table.insert(facts, "Measuring…") end
	return {
		title = "Overview", subtitle = table.concat(facts, " · "), bar = bar, toolbar = {measure = not measuring},
		lists = {categories = categories},
		notice = Model.db.notice or "",
		hidden = {removeSafe = safe == 0 or measuring, access = denied == 0, notice = Model.db.notice == nil},
		disabled = {removeSafe = safe == 0, smart = Model.db.smartLoading},
		accessNote = denied > 0 and (Format.plural(denied, "location") .. " could not be read. Full Disk Access lets Diskmap measure them.") or "",
	}
end

function Overview:open(_, _, row) if row then self.app.show(row.id) end end

-- Queues every safe row from every measured source.
function Overview:removeSafe() return self.rows:removeSafe(Items:all()) end
function Overview:measure() return self.app.measure() end
function Overview:smart() return self:flow("Cleanup"):smart() end
function Overview:access() self.app.service.openSettings("privacy") end

return routes
