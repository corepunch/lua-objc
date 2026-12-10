_G.__headless = true
local t = require("TestKit")
local ns = require("AppKit")
local xml = require("ui.xml")
local Template = require("ui.template")
for _, source in ipairs({
	'<Button title="Run" action="missing"/>',
	'<Window><Commands><CommandMenu title="File"><MenuItem title="Run" action="missing"/></CommandMenu></Commands></Window>',
	'<Window><Toolbar><ToolbarItem id="run" label="Run" action="missing"/></Toolbar></Window>',
}) do t.assertThrows(function() xml.render(source, {actions = {}}, ns) end, "unbound action is rejected during construction") end
local path = os.tmpname() .. ".etlua"
local file = assert(io.open(path, "w")); file:write('<Button id="run" title="Run" action="run"/>'); file:close()
local template = Template.new(ns.VStack {}, path, ns)
local _, refs = template:update({actions = {run = function() end}})
t.assertThrows(function() template:update({actions = {}}) end, "unchanged markup cannot conceal a removed action")
t.assertEqual(refs.run.title, "Run", "a refused update preserves the mounted control")
template:dispose(); os.remove(path)
local parent = ns.Window {visible = false}
local function build() return ns.Sheet {title = "Test", width = 300, height = 150} end
local sheet = ns.presentSheet(build, {parent = parent})
t.assertEqual(sheet.size.height, 150, "explicit sheet heights remain unchanged")
t.assertThrows(function() ns.presentSheet(build, {parent = parent}) end, "headless sheets enforce one parent")
ns.dismiss(sheet)
t.expect(ns.presentSheet(build, {parent = parent}), "dismiss releases the parent")
local other, disposed = ns.Window {visible = false}, 0
local fitted, fitRefs = xml.render('<Sheet width="380"><VStack id="body" padding="20" spacing="14"><Label text="Rename Playlist"/><TextField text="Learning"/><Button title="Save"/></VStack></Sheet>', {}, ns)
t.assertEqual(fitted.size.height, fitRefs.body.frame.size.height, "an unspecified sheet height fits its actual content")
t.expect(fitted.size.height < 170, "a short form does not inherit the old 240-point minimum")
fitted:sizeToFit(80)
t.assertEqual(fitted.size.height, 80, "content fitting respects the requested height limit")
fitted:sizeToFit(80.5)
t.expect(fitted.size.height <= 80.5, "native window rounding never exceeds a fractional limit")
t.assertThrows(function() fitted:sizeToFit(-1) end, "invalid fitting limits are rejected")
t.assertThrows(function() fitted:sizeToFit(math.huge) end, "infinite fitting limits are rejected")
t.assertThrows(function() fitted:sizeToFit(0 / 0) end, "NaN fitting limits are rejected")
local bounded = xml.render('<Sheet width="380"><ScrollView vertical="true" maxHeight="480"><VStack><Label text="One row"/></VStack></ScrollView></Sheet>', {}, ns)
t.expect(bounded.size.height < 50, "a bounded scroll region fits a short document rather than an arbitrary viewport")
bounded:close()
local limitedParent = ns.Window {visible = false, width = 500, height = 180}
local limited = ns.presentSheet(function()
	return xml.render('<Sheet width="380"><ScrollView vertical="true" maxHeight="480"><VStack height="1000"/></ScrollView></Sheet>', {}, ns)
end, {parent = limitedParent})
t.assertEqual(limited.size.height, 180, "automatic presentation caps a tall sheet to its parent")
ns.dismiss(limited)
limitedParent:close()
local narrow = xml.render('<Sheet width="200"><Label text="A description long enough to wrap at a narrow width but fit on fewer lines at a wider width." lines="0"/></Sheet>', {}, ns)
local wide = xml.render('<Sheet width="500"><Label text="A description long enough to wrap at a narrow width but fit on fewer lines at a wider width." lines="0"/></Sheet>', {}, ns)
t.expect(narrow.size.height > wide.size.height, "content fitting accounts for text wrapping at the actual width")
fitted:close(); narrow:close(); wide:close()
local failedScope
_G.__headless = false
local ok = pcall(ns.presentSheet, function()
	failedScope = ns.Scope.current()
	failedScope:add({dispose = function() disposed = disposed + 1 end})
	return {presentSheet = function() error("native presentation failed") end}
end, {parent = other})
_G.__headless = true
t.expect(not ok and failedScope.closed, "failed presentation closes its scope")
t.assertEqual(disposed, 1, "failed presentation disposes owned work exactly once")
t.expect(ns.presentSheet(build, {parent = other}), "failed presentation does not reserve the parent")
t.assertEqual(ns.Alert {title = "Confirm", parent = other, buttons = {"Cancel", "Run"}, response = 2}, 2, "headless parented alerts use scripted responses")
parent:close(); other:close()
os.exit(t.summary() and 0 or 1)
