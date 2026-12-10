local Format = require("apps.diskmap.helpers.Format")
local Breakdown = require("apps.diskmap.helpers.Breakdown")
local Recent = {view = "pages/Recent", queries = {reveal = true}}
local DAYS = 14

function Recent:activate()
	if not self.result and not self.loading then self:measure() end
end

function Recent:cancel()
	if self.job then self.app.service.cancel(self.job) end
	self.job, self.loading = nil, false
end

Recent.deactivate = Recent.cancel

function Recent:measure()
	self:cancel()
	self.cutoff = os.time() - DAYS * 86400
	self.loading, self.failure = true, nil
	self.app.refresh()
	local job = self.app.service.scanRecent(self.app.recentRoots(), self.cutoff, function(result, failure)
		self.job, self.loading, self.result, self.failure = nil, false, result, failure
		self.app.refresh()
	end)
	if self.loading then self.job = job end
end

function Recent:toggleFiles()
	self.files = not self.files
	self.app.refresh()
end

function Recent:reveal(_, _, row)
	if row and row.path then self.app.service.reveal(row.path) end
end

function Recent:data()
	local rows, createdBytes, modifiedBytes = {}, 0, 0
	local raw = self.result and (self.files and self.result.files or self.result.locations) or {}
	local home = self.app.model.home
	for _, record in ipairs(raw) do
		local path = record.path
		local display = Format.tilde(path, home)
		local name, detail = display, nil
		local made = record.createdBytes or 0
		if self.files then
			name = path:match("([^/]+)$") or display
			local created = record.created >= self.cutoff
			made = created and record.bytes or 0
			detail = (created and "Created " or "Modified ") .. os.date("%b %d", created and record.created or record.modified)
				.. " · " .. (display:match("^(.*)/[^/]+$") or display)
		else
			local modified, parts = record.bytes - made, {}
			if made > 0 then table.insert(parts, Format.size(made) .. " created") end
			if modified > 0 then table.insert(parts, Format.size(modified) .. " older files modified") end
			detail = table.concat(parts, " · ")
		end
		createdBytes = createdBytes + made
		modifiedBytes = modifiedBytes + record.bytes - made
		table.insert(rows, {id = path, path = path, name = name, subtitle = detail,
			bytes = record.bytes, size = Format.size(record.bytes),
			icon = self.files and "doc" or "folder", color = made >= record.bytes / 2 and "systemBlue" or "systemTeal"})
	end
	table.sort(rows, function(a, b)
		if a.bytes ~= b.bytes then return a.bytes > b.bytes end
		return a.path < b.path
	end)
	local bar = Breakdown.build({
		{name = "Created", bytes = createdBytes, color = "systemBlue"},
		{name = "Older files modified", bytes = modifiedBytes, color = "systemTeal"},
	}, self.files and "Largest recent files shown" or "Recent activity in the locations shown")
	if bar then
		for _, row in ipairs(rows) do
			row.relative = row.bytes / bar.total
		end
	end
	local partial = self.result and self.result.partial
	local subtitle = "Last " .. DAYS .. " days"
	if bar then subtitle = subtitle .. " · " .. Format.atLeast(bar.total, partial) end
	return {rows = rows, lists = #rows > 0 and {rows = rows} or nil, scanning = self.loading, files = self.files,
		failure = self.failure, incomplete = partial, title = "Recent Disk Activity", subtitle = subtitle, bar = bar,
		toolbar = {measure = not self.loading}}
end

return {recent = Recent}
