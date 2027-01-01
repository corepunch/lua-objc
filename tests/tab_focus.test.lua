_G.__headless = true

-- Tab moves the keyboard between fields in the order they read, in windows
-- and in sheets, also between fields a template builds after they opened.
local t = require("TestKit")
local ns = require("AppKit")
local native = require("AppKitNative")
local xml = require("ui.xml")
local Template = require("ui.template")

local path = os.tmpname()
local file = assert(io.open(path, "w"))
file:write([[
<VStack id="form-<%= step %>" spacing="8" width="200">
	<TextField id="first" placeholder="Email" />
	<TextField id="second" placeholder="Password" secure="true" />
	<TextField id="third" placeholder="Name" />
</VStack>]])
file:close()

local function check(window, host, where)
	local template = Template.new(host, path, ns)
	for step = 1, 2 do
		local _, refs = template:update({step = step})
		local label = where .. ", form " .. step
		window:focus(refs.first)
		t.expect(ns.isFirstResponder(window, refs.first), label .. ": the first field has the keyboard")
		native._windowTestTab(window)
		t.expect(ns.isFirstResponder(window, refs.second), label .. ": Tab moves to the password")
		native._windowTestTab(window)
		t.expect(ns.isFirstResponder(window, refs.third), label .. ": and on to the third field")
		native._windowTestTab(window, true)
		t.expect(ns.isFirstResponder(window, refs.second), label .. ": Shift-Tab moves back")
	end
	template:dispose()
end

local host = ns.VStack({width = 300, height = 200})
local window = ns.Window({visible = false, width = 400, height = 300, host})
check(window, host, "window")

local sheet, refs = ns.presentSheet(function()
	return xml.render('<Sheet width="300" height="200"><VStack id="mount" /></Sheet>', {}, ns)
end, {parent = window})
check(sheet, refs.mount, "sheet")
ns.dismiss(sheet)
os.remove(path)
os.exit(t.summary() and 0 or 1)
