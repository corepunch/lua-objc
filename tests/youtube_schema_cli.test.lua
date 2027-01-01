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
t.assertEqual(#config.tables, 12)
for _, tableConfig in ipairs(config.tables) do
	if tableConfig["$id"] == "apple-sign-in-challenges" then
		t.expect(tableConfig.rowSecurity and #tableConfig["$permissions"] == 0, "only the server can access Apple challenges")
		t.assertEqual(tableConfig.columns[1].key, "sessionId")
	elseif tableConfig["$id"] == "apple-links" then
		t.expect(tableConfig.rowSecurity and #tableConfig["$permissions"] == 0, "Apple links are server-only")
		t.assertEqual(tableConfig.indexes[1].type, "unique")
		t.assertEqual(tableConfig.indexes[1].columns[1], "userId")
	elseif tableConfig["$id"]:match("^catalog%-") then
		t.assertEqual(tableConfig["$permissions"][1], 'read("any")', "catalog metadata is public and server-written")
	else t.assertEqual(tableConfig["$permissions"][1], 'create("users")', "a person's own rows are written by the app") end
end
t.assertEqual(config.functions[2]["$id"], "video-browser-catalog")
t.assertEqual(#config.functions[2].execute, 0, "only the server can run catalog maintenance")
t.assertEqual(config.functions[1].scopes[3], "users.read", "the data function checks Apple account ownership")
t.assertEqual(config.functions[1].scopes[4], "users.write", "only the signed-in function can remove accounts")
t.assertEqual(#config.functions[2].scopes, 2, "catalog refresh has no account permissions")
os.remove(path)
os.exit(t.summary() and 0 or 1)
