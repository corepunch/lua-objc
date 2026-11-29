local t = require("TestKit")
local app = "apps/adventure-arena"
local root = app .. "/zilscript"
package.path = root .. "/?.lua;" .. package.path
local StorySizes = dofile(app .. "/tools/story_sizes.lua")

local meridian = StorySizes.measure(root, "books/blackout-at-meridian",
	"blackout-at-meridian.zil", "books.blackout-at-meridian")
t.assertEqual(meridian.rooms, 32, "the four city areas are part of the playable room inventory")
t.assertEqual(meridian.setup, 0)
t.assertEqual(meridian.objects, 58, "split definitions count once per object")
t.assertEqual(meridian.takeable, 5, "description-only declarations retain the sheet's flags")

local battleworld = StorySizes.measure(root, "books/last-door-of-battleworld",
	"last-door-of-battleworld.zil", "books.last-door-of-battleworld")
t.assertEqual(battleworld.rooms, 32, "qualified imports include the three evacuation districts")
t.assertEqual(battleworld.setup, 1, "the Signal Desk is setup only")
t.assertEqual(battleworld.takeable, 5, "TRYTAKEBIT scenery is excluded from takeables")

local zork = StorySizes.measure(root, "infocom/zork1", "zork1.zil", "infocom.zork1")
t.assertEqual(zork.rooms, 110, "Zork I matches the reference size")
t.assertEqual(zork.takeable, 60, "Zork I source includes alternate item states")

local zork3 = StorySizes.measure(root, "infocom/zork3", "zork3.zil", "infocom.zork3")
t.assertEqual(zork3.rooms, 89, "uppercase historical imports resolve without counting unused files")

os.exit(t.summary() and 0 or 1)
