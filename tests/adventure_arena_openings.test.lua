local t = require("TestKit")
local Catalog = require("apps.adventure-arena.Catalog")
local GermanCatalog = require("apps.adventure-arena.zilscript.books-de.Catalog")
local Session = require("apps.adventure-arena.zilscript.zilscript.reader.Session")
local ZILRuntime = require("apps.adventure-arena.services.ZILRuntime")

local function checkOpening(book)
	local german = book.id:match("^books%-de%.")
	local reader = Session.new {
		engineFactory = function(game, seed) return ZILRuntime.new(game, nil, seed) end,
		newSeed = function() return 97 end,
	}
	local prepared = assert(reader:prepare(book))
	local profile = prepared.profiles[1]
	assert(reader:start(book, nil, profile and { id = profile.id }, prepared))
	local banner = reader.entries[1]
	t.assertEqual(banner.kind, "banner")
	t.assertEqual(banner.title, book.title)
	t.assertEqual(#banner.lines, 3)
	t.expect(banner.lines[1]:match(german and "^%S+ .+" or "^An? .+"), book.title .. " has a separate subtitle")
	local credit = book.author == "Unofficial fan adventure" and (book.author .. ", " .. book.year)
		or book.author == "Fan-Abenteuer" and ("Inoffizielles Fan-Abenteuer, " .. book.year)
		or ("Copyright © " .. book.year .. " " .. book.author)
	t.assertEqual(banner.lines[2], credit, book.title .. " uses its credited studio and year")
	t.expect(banner.lines[3]:match(german and "^Ausgabe %d+$" or "^Release %d+$"), book.title .. " has a separate release line")
	t.assertEqual(reader.entries[2].kind, "narration")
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
	local ok, response = reader:submit(german and "schau dich um" or "look")
	t.expect(ok and response:find("%S"), book.title .. " accepts LOOK from the starting room")
	if book.id == "books.bell-grew-leaves" then
		ok, response = reader:submit("examine bell")
		t.expect(ok and response:find("would only crack it", 1, true), "EXAMINE BELL explains why the bell cannot be struck hard")
	end
	local clues = {}
	local requests = german and { "hilfe", "tipp", "hinweis", "tipp", "hilfe" }
		or { "help", "hint", "hint", "hint", "help" }
	for i, command in ipairs(requests) do
		local accepted, text = reader:submit(command)
		t.expect(accepted and text:find("%S") and not text:find("know the word", 1, true)
			and not text:find("kenne dieses Wort", 1, true), book.title .. " understands " .. command)
		clues[i] = text
	end
	t.expect(clues[1] ~= clues[2], book.title .. " offers a second clue")
	t.assertEqual(clues[5], clues[4], book.title .. " repeats the last clue")
end

for _, book in ipairs(Catalog) do
	if book.id:match("^books%.") then checkOpening(book) end
end
for _, book in ipairs(GermanCatalog) do checkOpening(book) end

os.exit(t.summary() and 0 or 1)
