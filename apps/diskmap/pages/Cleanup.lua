local Model = require("data.model")
local Queue = require("apps.diskmap.models.CleanupQueue")
local Format = require("apps.diskmap.helpers.Format")
local Breakdown = require("apps.diskmap.helpers.Breakdown")
local Cleanup = {view = "pages/Cleanup", queries = {rowMenu = true}}

local ACTION_GROUPS = {trash = 1, erase = 2, delete = 2, runtimeDelete = 2,
	worktreeRemove = 3, worktreePrune = 3, brewCleanup = 4, uvCleanup = 4}

function Cleanup:data()
	local rows, size, incomplete = Queue:all(), 0, false
	local parts = {
		{name = "Finder Trash", bytes = 0},
		{name = "Simulator actions", bytes = 0},
		{name = "Git worktrees", bytes = 0},
		{name = "Package managers", bytes = 0},
	}
	local running, planning = Queue:running(), Model.db.smartLoading
	table.sort(rows, function(a, b)
		if (a.bytes or 0) ~= (b.bytes or 0) then return (a.bytes or 0) > (b.bytes or 0) end
		if a.name ~= b.name then return a.name < b.name end
		return a.id < b.id
	end)
	for _, item in ipairs(rows) do
		local bytes = Breakdown.bytes(item)
		size = size + bytes
		incomplete = incomplete or item.partial or item.bytes == nil or item.state ~= "measured"
		local part = parts[ACTION_GROUPS[item.action or "trash"]]
		part.bytes = part.bytes + bytes
	end
	local subtitle = #rows > 0 and Format.plural(#rows, "item") or ""
	if size > 0 or (#rows > 0 and not incomplete) then subtitle = subtitle .. " · " .. Format.atLeast(size, incomplete) .. " queued" end
	return {
		title = "Cleanup Queue", subtitle = subtitle, bar = Breakdown.build(parts, "Cleanup Queue"),
		lists = #rows > 0 and {queue = self:flow("Rows"):present(rows, os.time(), true)} or nil,
		hasItems = #rows > 0, notice = Model.db.notice or "", smartMessage = Model.db.smartMessage or "",
		hidden = {notice = Model.db.notice == nil},
		disabled = {emptyQueue = running or planning or #rows == 0, smart = running or planning},
		running = running, planning = planning,
	}
end

function Cleanup:removeRow(_, _, row)
	if row then return self:flow("Cleanup"):unqueue(row.id) end
end
function Cleanup:emptyQueue() return self:flow("Cleanup"):empty() end
function Cleanup:smart() return self:flow("Cleanup"):smart() end
function Cleanup:open(_, _, row)
	if row then self.app.service.reveal(row.path) end
end
function Cleanup:rowMenu(_, _, row)
	return self:flow("Rows"):menu(row and Queue:at(row.path))
end

return {cleanup = Cleanup}
