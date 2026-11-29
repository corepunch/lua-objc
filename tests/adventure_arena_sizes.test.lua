local t = require("TestKit")
local app = "apps/adventure-arena"
local root = app .. "/zilscript"
package.path = root .. "/?.lua;" .. package.path
local StorySizes = dofile(app .. "/tools/story_sizes.lua")

local meridian = StorySizes.measure(root, "books/blackout-at-meridian",
	"blackout-at-meridian.zil", "books.blackout-at-meridian")
t.assertEqual(meridian.rooms, 70, "the expanded city is part of the playable room inventory")
t.assertEqual(meridian.setup, 0)
t.assertEqual(meridian.objects, 132, "the story has neither a profile roster nor a portable stat sheet")
t.assertEqual(meridian.takeable, 7, "the rescue strap is really takeable")

local battleworld = StorySizes.measure(root, "books/last-door-of-battleworld",
	"last-door-of-battleworld.zil", "books.last-door-of-battleworld")
t.assertEqual(battleworld.rooms, 70, "the map includes the evacuation route and the three additional districts")
t.assertEqual(battleworld.setup, 1, "the Signal Desk is setup only")
t.assertEqual(battleworld.objects, 95, "the complete encounter and district objects are counted")
t.assertEqual(battleworld.takeable, 8, "three additional portable tools are counted without TRYTAKEBIT scenery")

local zork = StorySizes.measure(root, "infocom/zork1", "zork1.zil", "infocom.zork1")
t.assertEqual(zork.rooms, 110, "Zork I matches the reference size")
t.assertEqual(zork.takeable, 60, "Zork I source includes alternate item states")

local zork3 = StorySizes.measure(root, "infocom/zork3", "zork3.zil", "infocom.zork3")
t.assertEqual(zork3.rooms, 89, "uppercase historical imports resolve without counting unused files")

os.exit(t.summary() and 0 or 1)
