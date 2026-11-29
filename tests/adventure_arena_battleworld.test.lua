local t = require("TestKit")
local Store = require("apps.adventure-arena.Store")
local Adventures = require("apps.adventure-arena.models.Adventures")
local Session = require("apps.adventure-arena.zilscript.zilscript.reader.Session")
local Runtime = require("apps.adventure-arena.services.ZILRuntime")

local function reader()
	return Session.new { engineFactory = function(game, seed)
		return Runtime.new(game, nil, seed)
	end, newSeed = function() return 97 end }
end

Store.new()
Store.new()
local game = assert(Adventures:search("The Last Door of Battleworld")[1])
t.assertEqual(game.id, "books.last-door-of-battleworld")
local cover = assert(io.open(game.cover, "rb"))
t.assertEqual(cover:read(2), "\255\216", "catalog artwork is a JPEG")
cover:close()
local book = reader()
local setup = assert(book:prepare(game))
t.assertEqual(#setup.profiles, 3)
for _, profile in ipairs(setup.profiles) do
	local portrait = assert(io.open(profile.portrait, "rb"))
	t.assertEqual(portrait:read(8), "\137PNG\r\n\26\n")
	portrait:close()
end
t.assertEqual(setup.profiles[2].title, "Storm")
t.expect(book:start(game, nil, { id = "storm" }, setup))
t.expect(book:submit("north"))
t.assertEqual(book.roomTitle, "The Ridge")
local saved = book:snapshot()
local resumed = reader()
t.expect(resumed:start(game, saved))
t.assertEqual(resumed.roomTitle, "The Ridge")
t.assertEqual(resumed.engine:characterSheet().name, "Storm")
t.assertEqual(resumed.engine:characterSheet().portrait, setup.profiles[2].portrait, "printed sheet uses the selected card portrait")

for _, command in ipairs({
	"south", "take coil", "north", "put coil in relay", "north", "north", "pull winch", "north", "east", "north",
}) do
	assert(resumed:submit(command))
end
t.assertEqual(resumed.roomTitle, "Dispatch Yard")
local ok, output = resumed:submit("read passenger board")
t.expect(ok and output:find("Ren", 1, true), "dispatch has the rescued passengers")
local dispatch = reader()
assert(dispatch:start(game, resumed:snapshot()))
t.assertEqual(dispatch.roomTitle, "Dispatch Yard")
assert(dispatch:submit("north"))
local _, water = dispatch:submit("turn waterwheel")
t.expect(water:find("ferry rises from the mud", 1, true), "the restored reader can prepare the canal route")

os.exit(t.summary() and 0 or 1)
