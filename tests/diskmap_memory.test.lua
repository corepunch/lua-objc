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
local app = Controller.new(host.service, {isolated = true, page = "/memory"})
app:createWindow()
t.expect(app:windowData().memoryPage, "the native toolbar uses the Memory refresh action")
t.expect(app.commandActions.canRefreshMemory(), "the Memory refresh is available")
runtime[1].state = "Booted"
app.commandActions.refreshMemory()
t.assertEqual(app.page.refs.devices.rowCount, 1, "toolbar refresh detects a simulator booted elsewhere")
app:show("overview")
t.expect(not app:windowData().memoryPage and not app.commandActions.canRefreshMemory(), "the disk toolbar is restored on another page")
app:dispose()
os.exit(t.summary() and 0 or 1)
