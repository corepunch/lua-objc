local Flow = require("data.flow")
local Queue = require("apps.diskmap.models.CleanupQueue")
local Remove = require("apps.diskmap.flows.Remove")
local Model = require("data.model")
local Items = require("apps.diskmap.models.Items")
local Keeps = require("apps.diskmap.models.Keeps")
local Paths = require("apps.diskmap.helpers.Paths")
local Plan = require("apps.diskmap.services.CleanupPlan")
local Format = require("apps.diskmap.helpers.Format")
local Cleanup = Flow:extend()

function Cleanup:add(rows)
	if Queue:running() then return false end
	local changed = false
	for _, row in ipairs(rows) do
		if not Queue:at(row.path) and Remove.allowed(row) then
			local needsIdentity = row.smart or row.action == "trash" or row.action == nil
			local identity = needsIdentity and self.app.service.fileIdentity(row.path) or nil
			if not needsIdentity or (identity and not identity.symlink) then
				if Queue:add(row, identity) then changed = true end
			end
		end
	end
	if changed then self.app.refresh() end
	return changed
end

local groups = {
	builds = {category = "projects", owner = "Build system"},
	tmp = {category = "system", owner = "Temporary files"},
	logs = {category = "system", owner = "Old logs"},
	cache = {category = "system", owner = "Cache"},
	["app-cache"] = {category = "system", owner = "App cache"},
	xcode = {category = "xcode", owner = "Xcode"},
	updates = {category = "ai", owner = "Codex"},
	brew = {category = "packages", owner = "Homebrew", action = "brewCleanup", icon = "shippingbox.fill"},
	uv = {category = "packages", owner = "uv", action = "uvCleanup", icon = "shippingbox.fill"},
}

function Cleanup:smart()
	if Queue:running() or Model.db.smartLoading then return false end
	local app, home = self.app, Model.db.home
	Model.db.smartLoading, Model.db.smartMessage = true, nil
	app.show("cleanup")
	app.refresh()
	Plan.read(app.service, home, false, function(records, problem)
		if app.closed then return end
		Model.db.smartLoading = false
		if not records then Model.db.smartMessage = problem; app.refresh(); return end
		local protected = {}
		for _, row in ipairs(Items:all()) do
			if row.path and (Keeps:contains(row.id) or row.verdict == "keep"
				or (row.action == "none" and (row.verdict == "owner" or row.verdict == "system"))) then
				table.insert(protected, Paths.normalize(row.path))
			end
		end
		local rows = {}
		for _, record in ipairs(records) do
			local group = groups[record.kind]
			local known = Items:byPath(record.path)
			if not group or not Paths.validate(record.path, home) then goto skip end
			local key = Paths.normalize(record.path)
			for _, path in ipairs(protected) do
				if Paths.within(path, key) then goto skip end
			end
			local row = {}
			for field, value in pairs(known or {}) do row[field] = value end
			row.name = row.name or Format.tilde(record.path, home)
			row.category, row.owner = row.category or group.category, row.owner or group.owner
			if group.action then row.name, row.owner = group.owner .. " cleanup", group.owner end
			row.icon = row.icon or group.icon
			row.id, row.path = row.id or record.path, record.path
			row.bytes, row.used, row.directory = record.bytes, record.used, record.directory
			row.state, row.verdict, row.action, row.smart = "measured", row.verdict or "safe", group.action or "trash", true
			row.tool, row.option, row.smartKind = record.tool, record.option, record.kind
			row.reason = "Matched the default cleanup rules in your Makefile."
			table.insert(rows, row)
			::skip::
		end
		local before = #Queue:all()
		self:add(rows)
		local added = #Queue:all() - before
		Model.db.smartMessage = added > 0 and (Format.plural(added, "item") .. " added by Smart Cleanup.")
			or "Smart Cleanup found no new items to queue."
		app.refresh()
	end)
	return true
end

function Cleanup:unqueue(id)
	if not Queue:running() and Queue:unqueue(id) then self.app.refresh(); return true end
	return false
end

function Cleanup:empty()
	local rows = Queue:all()
	if Queue:running() or Model.db.smartLoading or #rows == 0 then return false end
	Queue:setRunning(true)
	self.app.refresh()
	local started = Remove(self):rows(rows, function(result)
		for _, id in ipairs(result.completed) do Queue:unqueue(id) end
		Queue:setRunning(false)
		self.app.refresh()
	end)
	if not started then
		Queue:setRunning(false)
		self.app.refresh()
	end
	return started
end

return Cleanup
