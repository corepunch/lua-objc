local t = require("TestKit")
local xml = require("ui.xml")
local arguments
package.loaded.UIKitNative = {
	_idiom = function() return "phone" end,
	_sectionedGrid = function(...)
		arguments = table.pack(...)
		return {}
	end,
}
local ns = assert(loadfile("lua/embedded/UIKit.lua"))()
local actions = {
	cell = function() end,
	header = function() end,
	open = function() end,
	settled = function() end,
}
xml.render([[
<SectionedGrid columns="1" spacing="0" estimatedRowHeight="78" headerHeight="32"
	cell="cell" header="header" onSelect="open" onSettled="settled" />
]], { actions = actions }, ns)
t.assertEqual(arguments[1], 1)
t.assertEqual(arguments[2], 0)
t.assertEqual(arguments[7], 32)
t.assertEqual(arguments[9], actions.cell)
t.assertEqual(arguments[10], actions.header)
t.assertEqual(arguments[11], actions.open)
t.assertEqual(arguments[14], actions.settled, "save the visible row when scrolling has stopped")
t.assertEqual(arguments[15], 78)
xml.render('<SectionedGrid columns="3" cell="cell" />', { actions = actions }, ns)
t.assertEqual(arguments[15], nil, "regular grids keep their fixed row sizing")
t.assertEqual(arguments[14], nil)
os.exit(t.summary() and 0 or 1)
