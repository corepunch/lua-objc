local Flow = require("data.flow")
local Cleanup = require("apps.diskmap.flows.Cleanup")
local Items = require("apps.diskmap.models.Items")
local Simulators = require("apps.diskmap.helpers.Simulators")
local SimulatorActions = Flow:extend()

function SimulatorActions:delete(row)
	local target = {}
	for key, value in pairs(row) do target[key] = value end
	target.action, target.verdict = "delete", "review"
	return Cleanup(self):add({target})
end

-- Passing no row shuts down all booted devices. The simulator service is
-- authoritative, so recheck it after confirmation and refresh it afterwards.
function SimulatorActions:shutdown(row, completion)
	local app, service = self.app, self.app.service
	local title = row and "Shut Down" or "Shut Down All"
	local target = row and (row.path or row.name) or "All simulators"
	local prompt = row and (row.name .. " and any apps or tests running on it will stop.")
		or "All running simulators and any apps or tests running on them will stop."
	if app.shuttingDownSimulators or not service.confirmAction(title, prompt .. " Installed apps and data are kept.") then return false end
	app.shuttingDownSimulators = true
	app.refresh()
	local function finish(listed, problem)
		app.shuttingDownSimulators = nil
		if app.closed then return end
		if listed then Items:updateSimulatorDevices(listed) end
		if problem then service.showError("Could Not Shut Down Simulators", problem) end
		if completion then completion() end
		app.refresh()
	end
	service.simulatorDevices(function(listed, problem)
		if app.closed then return end
		if not listed then return finish(nil, problem or "The device list could not be read.") end
		local argv, refusal
		if row then
			local device = Simulators.refresh(row, listed)
			if not device then return finish(listed, "The device is no longer listed.") end
			argv, refusal = Simulators.command("shutdown", device)
			if not argv then return finish(listed, refusal.message) end
		else
			for _, device in ipairs(Simulators.deviceRows(listed.devices, {})) do
				if device.deviceState == "Booted" then argv = {"/usr/bin/xcrun", "simctl", "shutdown", "all"}; break end
			end
			if not argv then return finish(listed) end
		end
		service.command(argv, function(ok, output)
			if app.closed then return end
			app.log(title, ok, nil, target, output)
			local failure = not ok and (output and output ~= "" and output or "The command failed.") or nil
			service.simulatorDevices(function(current) finish(current, failure) end)
		end)
	end)
	return true
end

return SimulatorActions
