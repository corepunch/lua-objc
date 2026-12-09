local Breakdown = require("apps.diskmap.helpers.Breakdown")
local Format = require("apps.diskmap.helpers.Format")
local ProcessMemory = require("apps.diskmap.helpers.ProcessMemory")
local Simulators = require("apps.diskmap.helpers.Simulators")
local Memory = {view = "pages/Memory"}

function Memory:activate()
	self.active = true
	self:reload()
end

function Memory:deactivate()
	self.active, self.capture = false, nil
end

Memory.cancel = Memory.deactivate

function Memory:reload()
	local capture = {}
	self.capture = capture
	self.app.refresh()
	local remaining = 2
	local function received()
		remaining = remaining - 1
		if remaining ~= 0 or self.capture ~= capture then return end
		self.snapshot, self.capture = capture, nil
		self.app.refresh()
	end
	self.app.service.processMemory(function(processes, failure)
		capture.groups = ProcessMemory.groups(processes or {})
		capture.memoryError = failure
		received()
	end)
	self.app.service.simulatorDevices(function(listed, failure)
		capture.devices = Simulators.deviceRows(listed and listed.devices or {}, {})
		capture.simulatorError = failure
		received()
	end)
end

function Memory:shutdown(row)
	return self:flow("SimulatorActions"):shutdown(row, function()
		if self.active then self:reload() end
	end)
end

function Memory:shutdownDevice(_, _, row)
	if row and row.deviceState == "Booted" then return self:shutdown(row) end
end

function Memory:shutdownAll()
	return self:shutdown(nil)
end

function Memory:data()
	local snapshot = self.snapshot or {}
	local groups, devices, parts = {}, {}, {}
	local total, other, booted = 0, 0, 0
	local claimed = {}
	local busy = self.app.shuttingDownSimulators == true
	local loading = self.capture ~= nil
	local measured = snapshot.groups or {}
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
		total = total + group.bytes
		if index <= 5 then
			table.insert(parts, {name = group.name, bytes = group.bytes, color = color})
		else
			other = other + group.bytes
		end
	end
	if other > 0 then table.insert(parts, {name = "Remaining groups", bytes = other, color = "systemGray"}) end
	for _, device in ipairs(snapshot.devices or {}) do
		if device.running then
			local canShutDown = device.deviceState == "Booted"
			if canShutDown then booted = booted + 1 end
			table.insert(devices, {id = device.id, udid = device.udid, icon = device.icon, color = "systemIndigo",
				name = device.name, subtitle = device.owner, detail = device.detail, deviceState = device.deviceState,
				shutdownHelp = "Shut down " .. device.name, stoppable = canShutDown and not busy and not loading})
		end
	end
	return {title = "Memory", subtitle = total > 0 and (Format.size(total) .. " resident · " .. Format.plural(#groups, "group")) or "",
		bar = Breakdown.build(parts, "Resident memory of the process groups shown"),
		ready = self.snapshot ~= nil, unavailable = snapshot.memoryError ~= nil and snapshot.simulatorError ~= nil, busy = busy,
		hasGroups = #groups > 0, hasDevices = #devices > 0, canShutDownAll = booted > 0 and not busy and not loading,
		memoryError = snapshot.memoryError, simulatorError = snapshot.simulatorError,
		lists = {groups = #groups > 0 and not snapshot.memoryError and groups or nil,
			devices = #devices > 0 and not snapshot.simulatorError and devices or nil}}
end

return {memory = Memory}
