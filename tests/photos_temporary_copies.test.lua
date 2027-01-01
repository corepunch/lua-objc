-- Copies left behind when the app quits are removed at the next launch.
-- Compiles the plugin's real cleanup code against a scratch directory.
local function run(command)
	local pipe = assert(io.popen("(" .. command .. ") 2>&1", "r"))
	local output = pipe:read("a")
	return pipe:close(), output
end

local _, root = run("mktemp -d -t photos-copies")
root = root:gsub("%s+$", "")
assert(root:match("photos%-copies"), root)
local file = assert(io.open(root .. "/main.swift", "w"))
file:write([[
import Foundation
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let manager = FileManager.default
func write(_ name: String) { try! Data([1]).write(to: root.appendingPathComponent(name)) }
let id = "0172A7B2-A6E6-4EA7-84E4-4036CA9FF931"
for name in [id + ".heic", id + ".jpeg", id + ".mov", id + ".json", "notes.heic", "lua-objc-assets"] { write(name) }
try! manager.createDirectory(at: root.appendingPathComponent(id), withIntermediateDirectories: false)
write(id + "/partial.mov")
let found = TemporaryCopies.leftovers(in: root)
write("1172A7B2-A6E6-4EA7-84E4-4036CA9FF931.heic")
TemporaryCopies.remove(found)
print(try! manager.contentsOfDirectory(atPath: root.path).sorted().joined(separator: ","))
precondition(TemporaryCopies.leftovers(in: root.appendingPathComponent("missing")).isEmpty)
]])
file:close()
local ok, output = run(("mkdir %s/tmp && xcrun swiftc -Onone -o %s/check src/plugins/photos/TemporaryCopies.swift %s/main.swift && %s/check %s/tmp")
	:format(root, root, root, root, root))
run("rm -rf '" .. root .. "'")
assert(ok, output)
local left = output:gsub("%s+$", "")
-- Files of other features stay, and so does a copy prepared after the listing.
assert(left == "0172A7B2-A6E6-4EA7-84E4-4036CA9FF931.json,1172A7B2-A6E6-4EA7-84E4-4036CA9FF931.heic,lua-objc-assets,notes.heic", left)
