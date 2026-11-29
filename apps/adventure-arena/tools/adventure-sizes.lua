local tools = arg[0]:match("^(.*)/[^/]+$") or "."
local app = tools .. "/.."
local root = app .. "/zilscript"
package.path = root .. "/?.lua;" .. package.path

local report = dofile(tools .. "/story_sizes.lua").report(root)
local output = app .. "/docs/adventure-sizes.md"
local file = assert(io.open(output, "wb"))
assert(file:write(report))
assert(file:close())
print("Wrote " .. output)
