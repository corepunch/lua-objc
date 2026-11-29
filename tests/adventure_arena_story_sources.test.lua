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
	local names = dir == "books/blackout-at-meridian"
		and { "monsters.zil", "people.zil", "places.zil", "rarities.zil", "things.zil" }
		or { "dungeon.zil" }
	local wordSources, declarationSources = {}, {}
	for _, path in ipairs(story.words) do wordSources[path] = true end
	for _, path in ipairs(story.declarations) do declarationSources[path] = true end
	t.assertEqual(#story.words, #names, dir .. " uses only its canonical world files as vocabulary sources")
	for _, name in ipairs(names) do
		local path = dir .. "/" .. name
		t.expect(wordSources[path], "reader gets vocabulary from " .. path)
		t.expect(declarationSources[path], "reader checks declarations in " .. path)
		t.expect(linted[path] == true, "make checks vocabulary in " .. path)
	end
	books = books + 1
end
assert(catalog:close())
t.expect(books > 0, "catalog has books")

os.exit(t.summary() and 0 or 1)
