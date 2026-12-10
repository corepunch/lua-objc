_G.__headless = true
local t = require("TestKit")
local Harness = require("tests.support.diskmap")
local Items = require("apps.diskmap.models.Items")
local ProcessMemory = require("apps.diskmap.helpers.ProcessMemory")

local groups = {}
for _, group in ipairs(ProcessMemory.groups({
	{pid = 20, parent = 1, bytes = 100, executable = "/Applications/Safari.app/Contents/MacOS/Safari"},
	{pid = 21, parent = 20, bytes = 25, executable = "/System/Library/WebKit/WebContent"},
	{pid = 22, parent = 1, bytes = 50, executable = "/System/Library/WebKit/WebContent"},
	{pid = 30, parent = 1, bytes = 200, executable = "/usr/libexec/launchd_sim"},
	{pid = 31, parent = 30, bytes = 15, executable = "/tmp/Sample.app/Contents/MacOS/Sample"},
	{pid = 40, parent = 1, bytes = 400, executable = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"},
})) do groups[group.name] = group end
t.assertEqual(groups.Safari.bytes, 125, "Safari includes a helper with a known parent")
t.assertEqual(groups["Other processes"].bytes, 50, "a helper without a known owner stays unattributed")
t.assertEqual(groups.Codex.bytes, 400, "Codex retains its own group inside the host app")
t.assertEqual(groups.Simulators.bytes, 215, "the simulator group includes apps running under a simulator host")

local host = Harness.env()
local fixture = host.service.fixture
local runtime = fixture.simulators.devices["com.apple.CoreSimulator.SimRuntime.iOS-26-0"]
runtime[1].state, runtime[2].state = "Booted", "Booted"
host.env.sources:run({"simulators"})
local first = Items:find(runtime[1].udid)
local bytes = first.bytes
local memory = Harness.mount("memory", host)
t.assertEqual(memory.refs.devices.rowCount, 2, "only running devices appear")
t.expect(memory.refs.groups.rowCount >= 7, "the grouped process list is populated")
t.assertEqual(host.lists.groups[1].relative, 1, "the largest memory group fills the row meter")
t.expect(host.lists.groups[2].relative > 0 and host.lists.groups[2].relative < 1, "smaller memory groups have proportional meters")
local before = host.presented.bar.total
fixture.confirm = false
memory.actions.shutdownAll()
t.assertEqual(memory.refs.devices.rowCount, 2, "cancelling bulk shutdown keeps both devices booted")
fixture.confirm = true
memory.actions.shutdownDevice(nil, nil, host.lists.devices[1])
t.assertEqual(memory.refs.devices.rowCount, 1, "the individual action stops one device")
local individual = fixture.calls[#fixture.calls]
t.assertEqual(individual[3], "shutdown", "the action uses simctl shutdown")
t.expect(individual[4] ~= "all", "a single-device action uses its UDID")
t.expect(host.presented.bar.total < before, "the memory snapshot refreshes after shutdown")

memory.actions.shutdownAll()
local bulk = fixture.calls[#fixture.calls]
t.assertEqual(table.concat(bulk, " "), "/usr/bin/xcrun simctl shutdown all", "the bulk action uses simctl shutdown all")
t.expect(memory.refs.devices == nil and not host.presented.hasDevices, "the device list clears after the batch")
t.assertEqual(Items:find(first.udid).deviceState, "Shutdown", "the disk view also reflects the new device state")
t.assertEqual(Items:find(first.udid).bytes, bytes, "shutdown leaves the disk measurement in place")
t.assertEqual(#runtime, 2, "shutdown leaves both device definitions available")
local Controller = require("apps.diskmap.Controller")
local app = Controller.new(host.service, {isolated = true, page = "/overview"})
app:createWindow()
t.expect(app.navigation.badges.memory ~= nil, "the Memory badge appears before visiting the Memory page")
local refresh
for _, item in ipairs(app.window.toolbar.items) do
	if item.itemIdentifier == "refresh" then refresh = item end
end
t.expect(refresh ~= nil and refresh.label == "Refresh", "the native toolbar has a single Refresh item")
app:show("memory")
t.expect(app.commandActions.canRefresh(), "Refresh is available on Memory")
runtime[1].state = "Booted"
app.commandActions.refresh()
t.assertEqual(app.page.refs.devices.rowCount, 1, "Refresh detects a simulator booted elsewhere")
t.assertEqual(app.navigation.badges.memory, app.pageSubtitle:match("^(.-) resident"), "the Memory badge and page show the same measurement")
app:show("recent")
app.page.request.result = nil
app.commandActions.refresh()
t.expect(app.page.request.result ~= nil and app.page.refs.rows.rowCount > 0, "Refresh repeats the Recent Disk Activity scan")
app:show("xcode")
local measured
local run = app.env.sources.run
app.env.sources.run = function(sources, requested)
	measured = requested
	return run(sources, requested)
end
app.commandActions.refresh()
t.assertEqual(table.concat(measured or {}, " "), "xcode", "a source refresh measures only that source")
app:show("history")
t.expect(not app.commandActions.canRefresh() and not refresh.enabled, "the same native item is disabled for history")
local installedRefresh
for _, item in ipairs(app.window.toolbar.items) do
	if item.itemIdentifier == "refresh" then installedRefresh = item end
end
t.assertEqual(installedRefresh, refresh, "navigation retains the native toolbar item")
app:dispose()

local limited = require("apps.diskmap.services.Fixture").new({showcase = true})
limited.processMemory = function(done)
	done(nil, "The process list could not be read.", {
		physical = 8e9, active = 3e9, inactive = 1e9, wired = 1e9, compressed = 1e9, free = 2e9,
	})
end
limited.simulatorDevices = function(done) done(nil, "Device state could not be read.") end
local sandbox = Harness.env({service = limited})
local system = Harness.mount("memory", sandbox)
t.expect(not sandbox.presented.unavailable, "system memory remains available when both process commands fail")
t.assertEqual(sandbox.presented.subtitle, "8.0 GB physical memory", "installed memory is identified separately from resident totals")
t.assertEqual(sandbox.presented.systemBar.total, 8e9, "the system chart uses the actual page-state counts")
t.expect(system.refs.capacity ~= nil, "the fallback renders a native capacity bar")
t.expect(system.refs.groups == nil, "unavailable process groups are not presented as measured")
os.exit(t.summary() and 0 or 1)
