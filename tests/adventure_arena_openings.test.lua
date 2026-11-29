local t = require("TestKit")
local Catalog = require("apps.adventure-arena.Catalog")
local Session = require("apps.adventure-arena.zilscript.zilscript.reader.Session")
local ZILRuntime = require("apps.adventure-arena.services.ZILRuntime")

local function checkOpening(book)
	local reader = Session.new {
		engineFactory = function(game, seed) return ZILRuntime.new(game, nil, seed) end,
		newSeed = function() return 97 end,
	}
	local prepared = assert(reader:prepare(book))
	local profile = prepared.profiles[1]
	assert(reader:start(book, nil, profile and { id = profile.id }, prepared))
	t.expect(reader.scene and #reader.scene.paragraphs > 0, book.title .. " opens in a described room")
	t.assertEqual(reader.moves, 0)

	local introWords, openingWords = 0, 0
	for _, entry in ipairs(reader.entries) do
		for _, paragraph in ipairs(entry.paragraphs or {}) do
			local _, words = paragraph:gsub("%S+", "")
			openingWords = openingWords + words
			if entry.kind == "narration" then introWords = introWords + words end
		end
	end
	t.expect(introWords <= 30, book.title .. " opening narration has " .. introWords .. " words")
	t.expect(openingWords <= 80, book.title .. " first screen has " .. openingWords .. " words of prose")
	local ok, response = reader:submit("look")
	t.expect(ok and response:find("%S"), book.title .. " accepts LOOK from the starting room")
	if book.id == "books.bell-grew-leaves" then
		ok, response = reader:submit("examine bell")
		t.expect(ok and response:find("would only crack it", 1, true), "EXAMINE BELL explains why the bell cannot be struck hard")
	end
end

for _, book in ipairs(Catalog) do
	if book.id:match("^books%.") then checkOpening(book) end
end

os.exit(t.summary() and 0 or 1)
