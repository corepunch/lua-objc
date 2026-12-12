_G.__headless = true

local t = require("TestKit")
local ns = require("AppKit")
local SavedGames = require("apps.adventure-arena.models.SavedGames")
local JsonDocument = require("apps.adventure-arena.services.JsonDocument")
local Session = require("apps.adventure-arena.zilscript.zilscript.reader.Session")
local Adventures = require("apps.adventure-arena.models.Adventures")
local ZILRuntime = require("apps.adventure-arena.services.ZILRuntime")

-- ── The model keeps one autosave per adventure, newest first ─────────────
local written
local clock = 100
local memory = { load = function() return written end, save = function(value) written = value end }
local Store = require("apps.adventure-arena.Store")
SavedGames.clock = function() return clock end
Store.new { documents = { saves = memory } }
local saves = SavedGames
t.assertEqual(#saves:list(), 0, "a new library has no saved games")
t.expect(not saves:record({ gameId = "zork", commands = {} }),
	"opening a story without playing it is not saved")
t.expect(not saves:record({ commands = { "look" } }), "a save needs a game")
t.expect(saves:record({ gameId = "zork", seed = 7, commands = { "open mailbox" }, room = "West of House" }),
	"a played story is saved")
clock = 200
saves:record({ gameId = "planetfall", seed = 9, commands = { "up" }, room = "Gangway" })
t.assertEqual(saves:latest().gameId, "planetfall", "the most recently played story comes first")
clock = 300
saves:record({ gameId = "zork", seed = 7, commands = { "open mailbox", "read leaflet" }, room = "West of House" })
t.assertEqual(saves:latest().gameId, "zork", "playing again moves a story to the front")
t.assertEqual(#saves:find("zork").commands, 2, "a save replaces the previous one for the same story")
local firstGame = Adventures:all()[1]
saves:record({ gameId = firstGame.id, seed = 1, commands = { "look" } })
t.expect(saves:find(firstGame.id):adventure() == firstGame, "a save answers the adventure it belongs to")
saves:remove(firstGame.id)
t.assertEqual(#written.games, 2, "every saved story is persisted")

Store.new { documents = { saves = memory } }
local reloaded = SavedGames
t.assertEqual(#reloaded:list(), 2, "saves survive a relaunch")
t.assertEqual(reloaded:find("planetfall").room, "Gangway", "saved details survive a relaunch")
t.expect(reloaded:remove("planetfall"), "a saved story can be removed")
t.expect(not reloaded:remove("planetfall"), "removing twice reports nothing removed")
Store.new { documents = { saves = memory } }
t.assertEqual(#SavedGames:list(), 1, "removal is persisted")

Store.new { documents = { saves = { load = function() return { games = { 1, 2 } } end } } }
t.assertEqual(#SavedGames:list(), 0, "records that are not saves are skipped")
Store.new { documents = { saves = { load = function() return { games = { { gameId = 3 } } } end } } }
t.assertEqual(#SavedGames:list(), 0, "malformed records are skipped")
Store.new()
t.assertEqual(#SavedGames:list(), 0, "the model works without a document")
SavedGames.clock = os.time

-- ── The store is JSON in the platform document folder ─────────────────
local documents = {}
local fakeNs = {
	_documentRead = function(name) return documents[name] end,
	_documentWrite = function(name, body) documents[name] = body return true end,
	_jsonEncode = ns._jsonEncode,
	json_parse = ns.json_parse,
}
local store = JsonDocument.new(fakeNs, "test/saves.json")
t.expect(store.load() == nil, "a missing save file loads as nothing")
store.save({ games = { { gameId = "zork", commands = { "look" } } } })
t.expect(documents["test/saves.json"]:find('"zork"', 1, true) ~= nil, "the store writes JSON")
t.assertEqual(store.load().games[1].commands[1], "look", "the store reads back what it wrote")
documents["test/saves.json"] = "{not json"
t.expect(store.load() == nil, "an unreadable file loads as nothing")
t.expect(JsonDocument.new({}, "x.json").load() == nil, "a platform without documents loads nothing")

-- ── A seeded engine replays the same story ────────────────────────────
local sequence = ZILRuntime.random(42)
local again = ZILRuntime.random(42)
local draws = {}
for index = 1, 20 do
	local value = sequence(1, 6)
	table.insert(draws, value)
	t.expect(value >= 1 and value <= 6, "random(m, n) stays in range")
	t.assertEqual(again(1, 6), value, "the same seed draws the same sequence")
end
local unit = ZILRuntime.random(5)()
t.expect(unit >= 0 and unit < 1, "random() is a unit float")
local single = ZILRuntime.random(5)(3)
t.expect(single >= 1 and single <= 3, "random(n) draws from 1 to n")

local catalog = Adventures
-- The runtime routes io.open through this reader while it runs.
local open = io.open
local function readFile(path)
	local file = open(path, "r")
	if not file then return nil end
	local body = file:read("*a")
	file:close()
	return body
end
local function play(seed)
	local session = Session.new {
		engineFactory = function(game, gameSeed) return ZILRuntime.new(game, readFile, gameSeed) end,
		newSeed = function() return seed end,
	}
	return session
end
local planetfall = catalog:find("infocom.planetfall")
local first = play(1234)
t.expect(first:start(planetfall), "Planetfall starts with a seed")
for _, command in ipairs({ "look", "wait", "up", "look" }) do first:submit(command) end
local snapshot = first:snapshot()
t.assertEqual(snapshot.gameId, planetfall.id, "the snapshot names its game")
t.assertEqual(snapshot.seed, 1234, "the snapshot keeps the seed")
t.assertEqual(#snapshot.commands, 4, "the snapshot keeps every command")

local resumed = play(999)
t.expect(resumed:start(planetfall, snapshot), "a saved game resumes")
t.assertEqual(resumed.moves, first.moves, "the ship's clock resumes at the same time")
t.assertEqual(resumed.roomTitle, first.roomTitle, "the story resumes in the same room")
t.assertEqual(#resumed.entries, #first.entries, "the whole transcript is rebuilt")
t.assertEqual(resumed.scoreChange, 0, "replaying does not announce old points")
local last = resumed.entries[#resumed.entries]
local original = first.entries[#first.entries]
t.assertEqual(table.concat(last.paragraphs or {}, "\n"), table.concat(original.paragraphs or {}, "\n"),
	"the last page reads the same after resuming")

-- A parser refusal, a turn and an inventory query must survive a cold
-- JSON round trip in both editions of every App Store book. Use the same
-- player setup and streamed file path as the reader, without user files.
local Library = require("apps.adventure-arena.Library")
local originals = require("apps.adventure-arena.OriginalCatalog")
local function transcript(session)
	local lines = {}
	for _, entry in ipairs(session.entries) do
		table.insert(lines, entry.title or entry.text or entry.kind)
		for _, line in ipairs(entry.paragraphs or {}) do table.insert(lines, line) end
	end
	return table.concat(lines, "\n")
end
for _, language in ipairs({ "en", "de" }) do
	local options = { language = language, documents = { saves = store } }
	Store.new(options)
	local commands = language == "de" and { "xyzzyxyzzy", "warte", "inventar" }
		or { "xyzzyxyzzy", "wait", "inventory" }
	for _, book in ipairs(originals) do
		local id = Library.storyId(language, book.id:match("^books%.(.+)$"))
		local game = assert(Adventures:find(id), id)
		local session = play(97)
		local prepared = assert(session:prepare(game))
		local hero = prepared.profiles[1]
		local setup = hero and { id = hero.id, name = hero.title }
		assert(session:start(game, nil, setup, prepared))
		for _, command in ipairs(commands) do assert(session:submit(command)) end
		assert(SavedGames:record(session:snapshot()))
		Store.new(options)
		local saved = assert(SavedGames:find(id), id)
		local restored = play(42)
		assert(restored:start(saved:adventure(), saved))
		t.assertEqual(restored.seed, session.seed, id .. " restores the original random seed")
		t.assertEqual(restored.roomTitle, session.roomTitle, id .. " restores the room")
		t.assertEqual(restored.moves, session.moves, id .. " restores the clock")
		t.assertEqual(restored.score, session.score, id .. " restores the score")
		t.assertEqual(transcript(restored), transcript(session), id .. " restores the transcript")
		local ok1, reply1 = session:submit(commands[2])
		local ok2, reply2 = restored:submit(commands[2])
		t.expect(ok1 and ok2 and reply1 == reply2, id .. " continues identically after resume")
	end
end

os.exit(t.summary() and 0 or 1)
