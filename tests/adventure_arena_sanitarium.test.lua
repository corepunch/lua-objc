local t = require("TestKit")
local Runtime = require("apps.adventure-arena.services.ZILRuntime")
local Session = require("apps.adventure-arena.zilscript.zilscript.reader.Session")
local catalog = require("apps.adventure-arena.Catalog")

local game
for _, entry in ipairs(catalog) do
	if entry.id == "books.blackwood-horror" then game = entry end
end
assert(game)

local openFile = io.open
local function readFile(path)
	local file, err = openFile(path, "rb")
	if not file then return nil, err end
	local content = file:read("a")
	file:close()
	return content
end

local function reader()
	return Session.new {
		engineFactory = function(book, seed) return Runtime.new(book, readFile, seed) end,
		newSeed = function() return 97 end,
	}
end

local function submit(book, command, expected)
	local ok, output = book:submit(command)
	assert(ok, tostring(output))
	if expected then
		t.expect(output:find(expected, 1, true), command .. " should print " .. expected .. "\n" .. output)
	end
end

local book = reader()
assert(book:start(game))
for _, command in ipairs({ "north", "west", "north", "east", "north" }) do
	submit(book, command)
end
t.assertEqual(book.roomTitle, "Index Room")
submit(book, "search card index", "Neither is a heading")
for _, command in ipairs({ "west", "south" }) do submit(book, command) end
submit(book, "read transfer slip", "requested discharge")

local resumed = reader()
assert(resumed:start(game, book:snapshot()))
t.assertEqual(resumed.roomTitle, "Records Annex", "the reader restores the newly authored room")
submit(resumed, "north")
submit(resumed, "read admission ledger", "filed as ASH")
submit(resumed, "east")
submit(resumed, "search card index", "ward receipt")
submit(resumed, "take ward receipt", "Taken")
submit(resumed, "search card index", "only one receipt")

os.exit(t.summary() and 0 or 1)
