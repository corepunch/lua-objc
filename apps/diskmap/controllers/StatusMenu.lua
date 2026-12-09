local ns = require("AppKit")
local Items = require("apps.diskmap.models.Items")
local Keeps = require("apps.diskmap.models.Keeps")
local Queue = require("apps.diskmap.models.CleanupQueue")
local Model = require("data.model")
local Simulators = require("apps.diskmap.helpers.Simulators")
local SimulatorActions = require("apps.diskmap.flows.SimulatorActions")
local Format = require("apps.diskmap.helpers.Format")
local StatusMenu = {}; StatusMenu.__index = StatusMenu

function StatusMenu.new(app, openPage)
	local self = setmetatable({app = app, openPage = openPage, devices = {}}, StatusMenu)
	self.actions = SimulatorActions({app = app})
	self.item = ns.statusMenu({systemImage = "internaldrive", label = "Diskmap",
		items = Model.bound(app.model, function() return self:items() end),
		onOpen = Model.bound(app.model, function() self:refresh() end)})
	self:refresh()
	return self
end

function StatusMenu:refresh()
	if self.loading or not self.item then return end
	self.loading = true
	self.app.service.simulatorDevices(function(listed, problem)
		self.loading, self.problem = false, problem
		if not self.item then return end
		self.devices = Simulators.deviceRows(listed and listed.devices or {}, {})
		table.sort(self.devices, function(a, b)
			if (a.running == true) ~= (b.running == true) then return a.running == true end
			if a.name ~= b.name then return a.name < b.name end
			return a.udid < b.udid
		end)
		ns.refreshStatusMenu(self.item)
	end)
end

function StatusMenu:run(action, row)
	self.openPage("simulators")
	if action == "delete" then return self.actions:delete(row) end
	self.actions:shutdown(row, function() self:refresh() end)
end

function StatusMenu:items()
	local items = {
		{title = "Open Diskmap", systemImage = "internaldrive", action = function() self.openPage("overview") end},
		{title = "Recent Disk Activity", systemImage = "clock", action = function() self.openPage("recent") end},
		{title = "Memory", systemImage = "memorychip", action = function() self.openPage("memory") end},
		{title = "Show Simulators", systemImage = "iphone", action = function() self.openPage("simulators") end},
		{title = "Cleanup Queue" .. (#Queue:all() > 0 and (" (" .. #Queue:all() .. ")") or ""), systemImage = "trash",
			action = function() self.openPage("cleanup") end},
		{separator = true},
	}
	if #self.devices == 0 then
		table.insert(items, {title = self.problem and "Simulators unavailable" or (self.loading and "Loading simulators…" or "No simulators"), disabled = true})
	end
	local canShutDown = false
	for _, row in ipairs(self.devices) do
		canShutDown = canShutDown or row.deviceState == "Booted"
		local measured = Items:find(row.id)
		row.path = measured and measured.path or self.app.model.home .. "/Library/Developer/CoreSimulator/Devices/" .. row.udid
		row.bytes = measured and measured.bytes or nil
		local details = row.owner .. (row.bytes and (" · " .. Format.size(row.bytes)) or "")
		table.insert(items, {title = row.name .. " · " .. row.detail, systemImage = row.icon, children = {
			{title = details, disabled = true},
			{title = "Shut Down…", disabled = row.deviceState ~= "Booted", action = function() self:run("shutdown", row) end},
			{title = "Queue Device Deletion", disabled = Queue:running() or row.running ~= false or Keeps:contains(row.id) or Queue:at(row.path) ~= nil, action = function() self:run("delete", row) end},
		}})
	end
	if canShutDown then
		table.insert(items, {separator = true})
		table.insert(items, {title = "Shut Down All Simulators…", systemImage = "power",
			disabled = self.app.shuttingDownSimulators == true, action = function()
				self.openPage("memory")
				self.app.request("memory"):shutdownAll()
			end})
	end
	return items
end

function StatusMenu:dispose()
	if self.item then ns.removeStatusMenu(self.item); self.item = nil end
end

return StatusMenu
