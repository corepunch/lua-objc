_G.__headless = true
local t = require("TestKit")
local Harness = require("tests.support.diskmap")
local Items = require("apps.diskmap.models.Items")
local Remove = require("apps.diskmap.flows.Remove")
local Queue = require("apps.diskmap.models.CleanupQueue")

local function empty(host) return Harness.mount("cleanup", host).actions.emptyQueue() end
local function discard(host)
	local page = Harness.mount("cleanup", host)
	for _, entry in ipairs(Queue:all()) do page.actions.removeRow(nil, nil, entry) end
end

-- Review, act, confirm (VISION.md promise 3): nothing moves until the
-- person confirms, each item is checked again just before it goes, and a
-- history of what moved is written.
local host = Harness.env()
local service, home = host.service, host.env.model.home
local fixture = service.fixture
local freeBefore = service.diskSpace().freeKb
local function item(path) return Items:byPath(path) end

-- The confirmation names every item and what happens to it.
local title, message = Remove.confirmation({item(home .. "/Developer/meadow/build"), Items:find("runtime:A1B2C3D4-0002-4000-8000-000000000002"), item(home .. "/Developer/webshop/.claude/worktrees/checkout-flow-1a2b")})
t.assertEqual(title, "Remove 3 Items", "a batch is titled by its count")
t.expect(message:find("CMake build · meadow (480.0 MB) · Move to Trash", 1, true) and message:find("iOS 18.5 (7.2 GB) · Delete Runtime", 1, true), "each item has its verb")
t.expect(message:find("simctl", 1, true) and message:find("git worktree remove", 1, true) and message:find("put them back", 1, true), "the verbs are explained")
t.assertEqual((Remove.confirmation({item(home .. "/Developer/meadow/build")})), "Move to Trash", "one item is titled by its verb")

-- A kept item is never part of a bulk removal.
local Keeps = require("apps.diskmap.models.Keeps")
Keeps:toggle(home .. "/Library/Developer/Xcode/DerivedData/SymbolCache.noindex")

-- Declining the confirmation removes nothing.
local overview = Harness.mount("overview", host)
fixture.confirm = false
t.expect(overview.actions.removeSafe(), "queueing is independent of confirmation")
local queued = #Queue:all()
t.expect(queued > 1, "the toolbar can count a batch")
t.expect(not empty(host), "declining removes nothing")
t.assertEqual(#Queue:all(), queued, "declining keeps the selection")
t.assertEqual(service.diskSpace().freeKb, freeBefore, "and changes nothing on disk")
t.assertEqual(#service.operationLog(), 0, "and logs nothing")

-- The run: Chrome is open, so its cache is skipped; a build folder whose
-- project file went is skipped; everything else goes its own way.
local safe = 0
for _, row in ipairs(Items:all()) do if row.verdict == "safe" and Remove.allowed(row) then safe = safe + 1 end end
fixture.confirm = true
fixture.running["com.google.Chrome"] = true
service.trash(home .. "/Developer/meadow/CMakeLists.txt")
t.expect(empty(host), "cleanup runs only from the queue")
local notice = host.presented.notice
t.assertEqual(#Queue:all(), 2, "only skipped items remain queued")
discard(host)
t.expect(notice:find("moved to the Trash", 1, true), "the notice says what moved")
t.expect(notice:find("skipped because Google Chrome was open", 1, true), "an open app's cache is skipped and named")
t.expect(notice:find("skipped because the project file that identified it is gone", 1, true), "a build folder without its proof is skipped")
t.expect(notice:find("Free before", 1, true), "free space before and after is reported")
t.assertEqual(host.presented.hidden.notice, false, "the notice is shown")
t.expect(service.diskSpace().freeKb > freeBefore + 20e9 / 1024, "the fixture freed what moved")
t.assertEqual(host.env.model.capacity.available, service.volumeCapacity().available, "whole-disk capacity follows the cleanup result")
t.assertEqual(item(home .. "/Library/Developer/Xcode/DerivedData/Tidepool-abcdefghijklmnopqrstuvwxyzabcd"), nil, "a moved item leaves the model without measuring again")
t.expect(item(home .. "/Library/Caches/com.google.Chrome") ~= nil, "a skipped item stays")
t.expect(item(home .. "/Developer/meadow/build") ~= nil, "a skipped build folder stays")
t.assertEqual(Items:find("runtime:A1B2C3D4-0002-4000-8000-000000000002"), nil, "a runtime was deleted through simctl")
t.assertEqual(Items:find("5C2E0F4A-3B5D-4C7E-8F9A-2B3C4D5E6F7A"), nil, "an unavailable device was deleted through simctl")
t.assertEqual(item(home .. "/Developer/webshop/.claude/worktrees/checkout-flow-1a2b"), nil, "a worktree was removed through git")
t.expect(not fixture:exists(home .. "/Developer/webshop/.claude/worktrees/checkout-flow-1a2b"), "and its files are gone")
local log = service.operationLog()
t.assertEqual(#log, safe, "every item, moved or skipped, is logged once")
local verbs = {}
for _, line in ipairs(log) do verbs[line:match("^[^\t]*\t([^\t]*)")] = true end
t.expect(verbs["Move to Trash"] and verbs["Delete Runtime"] and verbs["Remove Worktree"] and verbs["Delete Device"], "the log names each kind of action")
local history = Harness.mount("history", host)
t.assertEqual(history.refs.entries.rowCount, safe, "Action History shows every action")
t.expect(host.presented.subtitle:find("operations.log", 1, true), "and says where the log is")

-- One row from its page: erase keeps the device and empties it.
local simulators = Harness.mount("simulators", host)
local ipad = Items:find("7B3D1E5F-2A4C-4B6D-9E7F-1A2B3C4D5E6F")
table.insert(fixture.files, {path = ipad.path .. "/device.log", bytes = 18e6, used = os.time()})
t.expect(simulators.actions.removeRow(nil, nil, {id = ipad.id}), "the row queues an erase")
t.expect(Items:find(ipad.id).bytes > 1e9, "queueing leaves the displayed measurement and device intact")
local onSource
for _, row in ipairs(host.lists.list_devices) do if row.id == ipad.id then onSource = row end end
local queuedPage = Harness.mount("cleanup", host)
local inQueue = host.lists.queue[1]
t.expect(onSource.icon == inQueue.icon and onSource.color == inQueue.color and onSource.subtitle == inQueue.subtitle,
	"the queue reuses the device's source row presentation")
t.expect(onSource.removeIcon == "arrow.uturn.backward" and inQueue.removeIcon == onSource.removeIcon,
	"both lists offer the same Put Back icon")
t.expect(inQueue.detail:find("Erase", 1, true) and queuedPage.refs.queue.rowCount == 1, "the shared queue list labels the exact action")
t.assertEqual(host.presented.bar.total, inQueue.bytes, "queue breakdown measures only queued items")
t.assertEqual(host.presented.bar.segments[1].title, "Simulator actions", "queue breakdown groups items by their cleanup action")


t.expect(empty(host), "the queued erase runs after confirmation")
local after = Items:find(ipad.id)
t.expect(after ~= nil and after.bytes == 18e6, "Diskmap remeasures the erased device's remaining profile")
t.expect(host.presented.notice:find("Erased 1 simulator", 1, true) and not host.presented.notice:find("moved to the Trash", 1, true), "the notice reports an erase")

-- A running simulator is refused at the last check; a dirty worktree and a
-- kept item are never offered.
local iphone = Items:find("9A4C2D7E-1F3B-4A5C-8D6E-0F1A2B3C4D5E")
fixture.simulators.devices["com.apple.CoreSimulator.SimRuntime.iOS-26-0"][1].state = "Booted"
simulators = Harness.mount("simulators", host)
simulators.actions.removeRow(nil, nil, {id = iphone.id})
empty(host)
t.expect(host.presented.notice:find("Shut down the simulator", 1, true), "a device booted since it was listed is skipped")
discard(host)
local dirty = item(home .. "/.codex/worktrees/cart-fix/webshop")
local ok, why = Remove.allowed(dirty)
t.expect(not ok and why:find("uncommitted change", 1, true), "a worktree with changes cannot be removed, and says why")
local kept = Harness.mount("xcode", host)
local rows = host.lists.list_derived
local symbolCache
for _, row in ipairs(rows) do if row.name == "Symbol cache" then symbolCache = row end end
t.expect(symbolCache.removable == false and symbolCache.verdict == "keep", "a kept item cannot be removed")
local removed = 0
for _, row in ipairs(Items:inCategory("xcode")) do if row.verdict == "safe" and Remove.allowed(row) then removed = removed + 1 end end
t.assertEqual(removed, 0, "nothing safe is left on the Xcode page after the run")
t.expect(not kept.actions.removeSafe(), "so Remove Safe Items does nothing")

-- The Folder Map removes items in the home folder, never a standard folder.
local folder = Harness.mount("folder", host, {path = home .. "/Developer"})
folder.actions.removeRow(nil, nil, {id = home .. "/Developer/tooling", path = home .. "/Developer/tooling", name = "tooling", bytes = 1, directory = true})
t.expect(fixture:exists(home .. "/Developer/tooling"), "queueing from the Folder Map leaves the folder in place")
local record = Queue:at(home .. "/Developer/tooling")
t.expect(record and record.identity ~= nil, "the queued folder retains its original identity")
local page = Harness.mount("cleanup", host)
t.expect(page.actions.removeRow(nil, nil, record), "a row can be unqueued from review")
t.expect(fixture:exists(home .. "/Developer/tooling"), "unqueuing performs no removal")
folder = Harness.mount("folder", host, {path = home .. "/Developer"})
folder.actions.removeRow(nil, nil, {id = home .. "/Developer/tooling", path = home .. "/Developer/tooling", name = "tooling", bytes = 1, directory = true})
empty(host)
t.expect(not fixture:exists(home .. "/Developer/tooling"), "confirmed cleanup moves the folder")
t.expect(host.presented.notice:find("moved to the Trash", 1, true), "and the map says so")
folder = Harness.mount("folder", host, {path = home})
local errors = #fixture.errors
folder.actions.removeRow(nil, nil, {id = home .. "/Library", path = home .. "/Library", name = "Library", bytes = 1, directory = true})
t.expect(fixture:exists(home .. "/Library") and #fixture.errors == errors + 1, "a standard folder is refused with an explanation")

local protectedHost = Harness.env()
local protectedFixture = protectedHost.service.fixture
local protectedHome = protectedHost.env.model.home
local packagePath = protectedHome .. "/Developer/webshop/node_modules"
local cachePath = protectedHome .. "/.cache/codex-runtimes"
protectedFixture.trackedPaths = {[packagePath] = "node_modules/vendor.js\0"}
protectedFixture.processes = {"/Applications/ChatGPT.app/Contents/Resources/codex"}
local cleanup = require("apps.diskmap.flows.Cleanup")({app = protectedHost.env.context})
local packageRow = Items:byPath(packagePath)
t.expect(packageRow.projectRepository ~= nil, "a project output knows its Git repository")
t.expect(cleanup:add({packageRow, Items:byPath(cachePath)}), "project outputs and agent caches can be queued together")
t.expect(empty(protectedHost), "one confirmation checks both queued entries")
t.expect(protectedFixture:exists(packagePath) and protectedFixture:exists(cachePath), "running agent and tracked files are kept")
t.expect(protectedHost.presented.notice:find("tracked by Git", 1, true) and protectedHost.presented.notice:find("Codex was running", 1, true),
	"the cleanup report distinguishes the two skip reasons")
t.assertEqual(#Queue:all(), 2, "both protected entries remain in the queue")

local smartHost = Harness.env()
local smartService = smartHost.service
local smartHome = smartHost.env.model.home
local candidate = smartHome .. "/Developer/meadow/build"
local keptPath = smartHome .. "/.cache/codex-runtimes"
local generated = smartHome .. "/Library/Caches/SmartTest"
table.insert(smartService.fixture.files, {path = generated .. "/object", bytes = 4e6, used = 1})
local exists, command = smartService.exists, smartService.command
smartService.exists = function(path)
	return path == smartHome .. "/Developer/cleanup/Makefile" or exists(path)
end
local planCalls = 0
smartService.command = function(argv, callback)
	if argv[#argv] ~= "diskmap-plan" then return command(argv, callback) end
	planCalls = planCalls + 1
	local output = {'DISKMAP {"complete":true}'}
	local function add(path, kind)
		table.insert(output, 1, ('DISKMAP {"path":"%s","kind":"%s","bytes":4000000,"directory":true}'):format(path, kind))
	end
	if planCalls == 1 then add(candidate, "builds") end
	add(generated, "cache")
	add(keptPath, "app-cache")
	callback(true, table.concat(output, "\n"))
end
Keeps:toggle(keptPath)
local smartOverview = Harness.mount("overview", smartHost)
smartService.fixture.confirm = true
t.expect(smartOverview.actions.smart(), "Smart Cleanup requests a read-only plan")
t.expect(Queue:at(candidate) and Queue:at(generated) and not Queue:at(keptPath), "Smart Cleanup queues eligible rows and respects Keep")
t.expect(smartService.fixture:exists(candidate) and smartService.fixture:exists(generated), "planning does not touch files")
t.expect(empty(smartHost), "confirmed Smart Cleanup starts")
t.expect(planCalls == 2 and Queue:at(candidate) and smartService.fixture:exists(candidate), "a candidate omitted by a fresh plan is kept")
t.expect(not Queue:at(generated) and not smartService.fixture:exists(generated), "a current candidate goes to the Trash")

os.exit(t.summary() and 0 or 1)
