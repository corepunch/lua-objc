local t = require("TestKit")
local root = "apps/adventure-arena/zilscript"
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
local Story = require("zilscript.reader.Story")

local make = assert(io.popen("make -s -n -C " .. root .. " lint-zil"))
local commands = make:read("a")
assert(make:close())
local vocabulary = assert(commands:match("lua5%.4 scripts/check%-vocab%.lua ([^\n]+)"))
local linted = {}
for path in vocabulary:gmatch("%S+") do linted[path] = true end

local catalog = assert(io.popen("find " .. root .. "/books -mindepth 2 -maxdepth 2 -name game.json | sort"))
local books = 0
for manifest in catalog:lines() do
	local dir = assert(manifest:match("(/books/[^/]+)/game%.json$")):sub(2)
	local story = Story.of(dir, root)
	local dungeon = dir .. "/dungeon.zil"
	t.assertEqual(#story.words, 1, dir .. " has exactly one vocabulary source")
	t.assertEqual(story.words[1], dungeon)
	local found = false
	for _, path in ipairs(story.declarations) do found = found or path == dungeon end
	t.expect(found, "reader checks declarations in " .. dungeon)
	t.expect(linted[dungeon] == true, "make checks vocabulary in " .. dungeon)
	books = books + 1
end
assert(catalog:close())
t.expect(books > 0, "catalog has books")

os.exit(t.summary() and 0 or 1)
