local t = require("TestKit")
local tools = "apps/adventure-arena/tools/"
local compare = assert(loadfile(tools .. "compare-localized-zil.lua"))("compare-localized-zil").compare
local inventory = assert(loadfile(tools .. "story-localization-inventory.lua"))("story-localization-inventory")
local parser = require("zilscript.parser")

local source = [[
<INSERT-FILE "zork.main">
<OBJECT BELL (DESC "brass bell") (SYNONYM BELL CHIME) (ADJECTIVE BRASS) (INTERACTIONS "push")>
<ROUTINE HELLO () <TELL "A bright bell!">>
]]
local german = [[
<INSERT-FILE "zork-de.main">
<OBJECT BELL (DESC "Messingglocke") (SYNONYM GLOCKE) (ADJECTIVE MESSING) (INTERACTIONS "push")>
<ROUTINE HELLO () <TELL "Eine helle Glocke!">>
]]
local result = compare(parser.parse(source), parser.parse(german))
t.assertEqual(#result.issues, 0, "localized prose and object vocabulary preserve the story structure")
t.assertEqual(result.unchanged, 0, "all fixture prose is translated")
local wrong = german:gsub("zork%-de%.main", "zork.main"):gsub('"push"', '"pull"')
t.assertEqual(#compare(parser.parse(source), parser.parse(wrong)).issues, 2, "wrong base and changed action ID are flagged")

local path = os.tmpname()
local file = assert(io.open(path, "wb"))
file:write(source)
file:close()
local counts = inventory.measure({ path })
os.remove(path)
t.assertEqual(counts.strings, 2, "inventory ignores technical imports and interaction IDs")
t.assertEqual(counts.words, 5, "inventory counts words in prose and object names")
t.assertEqual(counts.vocabulary, 3, "inventory distinguishes authored vocabulary from prose")
os.exit(t.summary() and 0 or 1)
