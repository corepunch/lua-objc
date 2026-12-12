_G.__headless = true

local t = require("TestKit")
local ns = require("AppKit")
local bridge = require("AppKitNative")
local xml = require("ui.xml")
local Quotes = require("apps.adventure-arena.helpers.Quotes")
local Session = require("apps.adventure-arena.zilscript.zilscript.reader.Session")
local Runtime = require("apps.adventure-arena.services.ZILRuntime")

local book = {
	id = "books.blackout-at-meridian",
	title = "Blackout at Meridian",
	startFile = "blackout-at-meridian.zil",
}
local function newSession()
	return Session.new {
		engineFactory = function(game, seed) return Runtime.new(game, nil, seed) end,
		newSeed = function() return 97 end,
	}
end
local function prose(entry)
	return table.concat(entry.paragraphs, "\n")
end

local function plainTranscript(session, expectedPhrases)
	local data = session:presentation()
	data.reading = { font = "serif", fontSize = 18, lineSpacing = 8, alignment = "leading", primary = "primary", secondary = "secondary" }
	data.quoteRanges = Quotes.ranges
	data.resources = { youSaid = "You said %s" }
	local _, refs = xml.renderFile("apps/adventure-arena/views/sections/Transcript.etlua", data, ns)
	local checked = {}
	for index, entry in ipairs(data.entries) do
		for lineIndex, line in ipairs(entry.paragraphs or {}) do
			local paragraph = refs[string.format("paragraph_%d_%d", index, lineIndex)]
			local style = bridge._paragraphAttributes(paragraph, 0)
			t.assertEqual(style.firstLineIndent, data.reading.fontSize, "story prose indents by one em")
			t.assertEqual(style.headIndent, 0, "wrapped story lines align to the reading column")
			t.assertEqual(paragraph.text, line, "indentation preserves the story text")
			for _, phrase in ipairs(expectedPhrases) do
				local first, last = line:find(phrase, 1, true)
				if first then
					t.expect(paragraph, "the reader renders " .. phrase)
					for offset = utf8.len(line:sub(1, first - 1)), utf8.len(line:sub(1, last)) - 1 do
						t.expect(not bridge._paragraphAttributes(paragraph, offset).bold, phrase .. " uses regular weight")
					end
					checked[phrase] = true
				end
			end
		end
	end
	for _, phrase in ipairs(expectedPhrases) do t.expect(checked[phrase], "the transcript includes " .. phrase) end
end

local session = newSession()
assert(session:start(book))
t.assertEqual(session.roomTitle, "Meridian Bridge")
local openingProse = prose(session.scene)
t.expect(openingProse:find("wreck cuts off the relay station to the east", 1, true), "bridge prose names the blocked eastern route")
t.expect(not openingProse:find("\nExits", 1, true), "navigation belongs in the room prose")
assert(session:submit("west"))
t.expect(prose(session.openEntry):find("river stair opens when the relay is safe", 1, true), "west exit explains the relay gate")
assert(session:submit("down"))
t.expect(prose(session.openEntry):find("lower stair is unsafe while the tram swings overhead", 1, true), "down exit explains the tram safety gate")
assert(session:submit("examine tram"))
t.expect(prose(session.openEntry):find("its weight on the cable", 1, true), "tram inspection describes the cable load")
plainTranscript(session, { "relay station to the east", "lower stair is unsafe", "rescue strap", "weight on the cable" })

assert(session:submit("take rescue strap"))
assert(session:submit("tie strap to rails"))
assert(session:submit("rescue passengers"))
assert(session:submit("look"))
local opened = prose(session.openEntry)
t.expect(opened:find("relay station lies east", 1, true), "rescue restores the east route")
t.expect(not opened:find("lower stair is unsafe", 1, true), "rescue clears the stair restriction")
assert(session:submit("east"))
t.assertEqual(session.roomTitle, "Relay Station")
t.expect(prose(session.scene):find("bridge door west", 1, true), "relay prose names its bridge return")
t.expect(prose(session.scene):find("A gate blocks the stairs up.", 1, true), "relay prose keeps the feeder gate visible")

local restored = newSession()
assert(restored:start(book, session:snapshot()))
plainTranscript(restored, { "relay station to the east", "weight on the cable", "relay station lies east", "bridge door west" })
assert(restored:submit("turn inspection lamp"))
assert(restored:submit("pull lever"))
assert(restored:submit("west"))
t.assertEqual(restored.roomTitle, "Meridian Bridge")
assert(restored:submit("down"))
t.assertEqual(restored.roomTitle, "Handover Porch")

os.exit(t.summary() and 0 or 1)
