local t = require("TestKit")

t.assertEqual(_VERSION, "Lua 5.4", "AppKit uses the bundled Lua runtime")
local dependencies = assert(io.popen("otool -L build/AppKit.dylib"))
local libraries = dependencies:read("*a")
assert(dependencies:close())
t.expect(not libraries:match("liblua[^/]*%.dylib"), "AppKit must not depend on a replaceable external Lua library")
