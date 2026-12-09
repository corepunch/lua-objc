_G.__headless = true
local t = require("TestKit")
local Harness = require("tests.support.diskmap")
local Items = require("apps.diskmap.models.Items")
local Queue = require("apps.diskmap.models.CleanupQueue")
local Cleanup = require("apps.diskmap.flows.Cleanup")
local Simulators = require("apps.diskmap.helpers.Simulators")
local SimulatorActions = require("apps.diskmap.flows.SimulatorActions")
local StatusMenu = require("apps.diskmap.controllers.StatusMenu")
local host = Harness.env()
local fixture = host.service.fixture
local runtime = fixture.simulators.devices["com.apple.CoreSimulator.SimRuntime.iOS-26-0"]
local device = runtime[1]
device.state = "Booted"
host.env.sources:run({"simulators"})

local menu = setmetatable({app = host.env.context,
	devices = Simulators.deviceRows(fixture.simulators.devices, {})}, StatusMenu)
local entries = menu:items()
local entry = entries[7]
t.assertEqual(entries[3].title, "Memory", "the status menu opens Memory")
t.assertEqual(entries[#entries].title, "Shut Down All Simulators…", "the menu can stop all booted devices")
t.expect(entry.title:find("Booted", 1, true) ~= nil, "running device appears first in the status menu")
t.assertEqual(entry.children[2].disabled, false, "shutdown is offered for a booted device")
t.assertEqual(entry.children[3].disabled, true, "deleting a booted device is disabled")

local actions = SimulatorActions({app = host.env.context})
local row = Items:find(device.udid)
local stale = {udid = row.udid, running = row.running, deviceState = row.deviceState}
fixture.confirm = false
actions:shutdown(row)
t.assertEqual(device.state, "Booted", "cancelling shutdown keeps the device running")
fixture.confirm = true
actions:shutdown(row)
t.assertEqual(device.state, "Shutdown", "shutdown targets the single simulator")
t.expect(Simulators.command("delete", stale) == nil, "a stale booted row does not authorize deletion")

host.env.sources:run({"simulators"})
row = Items:find(device.udid)
fixture.confirm = false
local cleanup = Cleanup({app = host.env.context})
t.expect(actions:delete(row), "the status menu queues deletion without asking")
t.assertEqual(#Queue:all(), 1, "the queued device appears once")
t.expect(not cleanup:empty(), "cancelling cleanup runs no deletion")
t.assertEqual(runtime[1].udid, device.udid, "cancelling delete keeps the device")
fixture.confirm = true
cleanup:empty()
t.expect(Items:find(device.udid) == nil and runtime[1].udid ~= device.udid, "delete removes the selected profile and updates the list")
t.expect(host.env.model.notice ~= nil, "completion reports the simulator action")

local recent = Harness.mount("recent", host)
t.expect(recent.refs.rows.rowCount > 0, "recent activity shows measured locations")
recent.actions.toggleFiles()
t.expect(recent.refs.rows.rowCount > 0, "the page can show individual recent files")
local file = host.lists.rows[1]
t.expect(file.subtitle:find("Created", 1, true) ~= nil, "the file list shows the kind of change")
recent.actions.reveal(nil, nil, file)
t.assertEqual(fixture.revealed[#fixture.revealed], file.path, "opening a result reveals its real path")

os.exit(t.summary() and 0 or 1)
