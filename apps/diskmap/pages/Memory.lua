local Breakdown = require("apps.diskmap.helpers.Breakdown")
local Format = require("apps.diskmap.helpers.Format")
local ProcessMemory = require("apps.diskmap.helpers.ProcessMemory")
local Simulators = require("apps.diskmap.helpers.Simulators")
local Memory = {view = "pages/Memory"}

function Memory:readProcesses()
	if self.readingProcesses or self.app.closed then return end
	self.readingProcesses = true
	self.app.service.processMemory(function(processes, failure, systemMemory)
		self.readingProcesses = nil
		if self.app.closed then return end
		self.groups = ProcessMemory.groups(processes or {})
		self.memoryError = failure
		self.systemMemory = systemMemory
		local bytes = 0
		for _, group in ipairs(self.groups) do bytes = bytes + group.bytes end
		self.residentBytes = processes and bytes or nil
		self.app.refresh()
	end)
end

function Memory:measure()
	if self.readingDevices or self.app.closed then return end
	self.readingDevices = true
	self:readProcesses()
	self.app.refresh()
	self.app.service.simulatorDevices(function(listed, failure)
		self.readingDevices = nil
		if self.app.closed then return end
		self.devices = Simulators.deviceRows(listed and listed.devices or {}, {})
		self.simulatorError = failure
		self.app.refresh()
	end)
end

Memory.activate = Memory.measure

function Memory:shutdown(row)
	return self:flow("SimulatorActions"):shutdown(row, function() self:measure() end)
end

function Memory:shutdownDevice(_, _, row)
	if row and row.deviceState == "Booted" then return self:shutdown(row) end
end

function Memory:shutdownAll()
	return self:shutdown(nil)
end

function Memory:data()
	local groups, devices, parts = {}, {}, {}
	local total, other, booted = self.residentBytes or 0, 0, 0
	local claimed = {}
	local busy = self.app.shuttingDownSimulators == true
	local loading = self.readingProcesses or self.readingDevices
	local ready = self.groups ~= nil and self.devices ~= nil
	local measured = self.groups or {}
	local largest = measured[1] and measured[1].bytes or 0
	for index, group in ipairs(measured) do
		local color = "systemGray"
		if index <= 5 then
			if group.color and group.color ~= "systemGray" and not claimed[group.color] then color = group.color
			else
				for _, candidate in ipairs(Breakdown.colors) do
					if not claimed[candidate] then color = candidate; break end
				end
			end
			claimed[color] = true
		end
		table.insert(groups, {id = group.id, name = group.name, icon = group.icon, color = color,
			subtitle = (group.count == 1 and "1 process" or (group.count .. " processes")),
			size = Format.size(group.bytes), relative = group.bytes / largest})
		if index <= 5 then
			table.insert(parts, {name = group.name, bytes = group.bytes, color = color})
		else
			other = other + group.bytes
		end
	end
	if other > 0 then table.insert(parts, {name = "Remaining groups", bytes = other, color = "systemGray"}) end
	for _, device in ipairs(self.devices or {}) do
		if device.running then
			local canShutDown = device.deviceState == "Booted"
			if canShutDown then booted = booted + 1 end
			table.insert(devices, {id = device.id, udid = device.udid, icon = device.icon, color = "systemIndigo",
				name = device.name, subtitle = device.owner, detail = device.detail, deviceState = device.deviceState,
				shutdownHelp = "Shut down " .. device.name, stoppable = canShutDown and not busy and not loading})
		end
	end
	local system = self.systemMemory
	local systemBar = system and Breakdown.build({
		{name = "Active", bytes = system.active, color = "systemBlue"},
		{name = "Inactive", bytes = system.inactive, color = "systemTeal"},
		{name = "Wired", bytes = system.wired, color = "systemPurple"},
		{name = "Compressed", bytes = system.compressed, color = "systemOrange"},
		{name = "Free", bytes = system.free, color = "systemGray"},
	}, "System memory by page state")
	local subtitle = total > 0 and (Format.size(total) .. " resident · " .. Format.plural(#groups, "group"))
		or system and (Format.size(system.physical) .. " physical memory") or ""
	return {title = "Memory", subtitle = subtitle,
		bar = Breakdown.build(parts, "Resident memory of the process groups shown"),
		systemBar = systemBar,
		ready = ready,
		unavailable = not systemBar and self.memoryError ~= nil and self.simulatorError ~= nil, busy = busy,
		toolbar = {measure = not loading and not busy},
		hasGroups = #groups > 0, hasDevices = #devices > 0, canShutDownAll = booted > 0 and not busy and not loading,
		memoryError = self.memoryError, simulatorError = self.simulatorError,
		lists = ready and {groups = #groups > 0 and groups or nil, devices = #devices > 0 and devices or nil} or nil}
end

return {memory = Memory}
