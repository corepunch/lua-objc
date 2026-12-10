local t = require("TestKit")
local ns = require("AppKit")
local path = "build/youtube-schema-test.json"
local ok = os.execute("./lua-objc apps/youtube/backend/schema.lua fixture https://fra.cloud.appwrite.io/v1 " .. path)
t.expect(ok, "the CLI configuration is generated")
local file <close> = assert(io.open(path))
local config = ns.json_parse(file:read("*a"))
t.assertEqual(config.projectId, "fixture")
t.assertEqual(config.tablesDB[1]["$id"], "video-browser")
t.assertEqual(config.functions[1]["$id"], "video-browser-data")
t.assertEqual(#config.tables, 2)
for _, tableConfig in ipairs(config.tables) do
	t.assertEqual(#tableConfig["$permissions"], 0)
end
