_G.__headless = true
local t = require("TestKit")
local Library = require("apps.photos.models.Library")
local Review = require("apps.photos.models.SimilarReview")
local Store = require("apps.photos.services.ReviewStore")
local path = os.tmpname()
local function open() return Review.new(Store.new(path)) end
local function photo(id)
	return {id = id, date = 1700000000.125, modified = 1700000030.25, width = 3000, height = 2200, bytes = 400}
end

local items, groups = {}, {}
for i = 1, 500 do
	local a, b = photo("a" .. i), photo("b" .. i)
	table.insert(items, a)
	table.insert(items, b)
	groups[i] = {a, b}
end
local focus = groups[350]
for i = 1, 5 do
	local item = photo("extra" .. i)
	table.insert(focus, item)
	table.insert(items, item)
end
focus[4].modified = nil
local review = open()
review:start()
review:found({table.unpack(groups, 1, 300)}, 1, 1700000000.5)
t.assertEqual(open().before, 1700000000.5, "an unfinished search continues where it stopped")
review:toggle(groups[1][1])
review:found({table.unpack(groups, 301)}, 2)
t.expect(review.picked.a1, "picks survive the series found later")
t.assertEqual(open().before, nil)
review:toggle(groups[1][1])
review:toggle(groups[1][1])
review:toggle(focus[1])
review:toggle(focus[4])
review:scroll(350, 4, -26.5)
local function length()
	local f = assert(io.open(path, "rb"))
	local size = f:seek("end")
	f:close()
	return size
end
local bytes = length()
review:toggle(focus[5])
review:scroll(350, 4, -26.25)
t.assertEqual(length(), bytes, "scrolling and picking never grow the snapshot")

local library = Library.new()
items[1].modified = items[1].modified + 1
focus[1].screenshot = true
focus[5].favorite = true
focus[4].bytes = 1000
library:apply({items = items, done = true})
local restored = open()
restored:reconcile(library)
t.assertEqual(#restored.groups, 499)
t.assertEqual(restored.anchor[1], 349)
t.assertEqual(restored.anchor[2], 3)
t.assertEqual(restored.anchor[3], -26.25)
t.assertEqual(restored.groups[349][3], focus[4], "resolved against today's metadata")
t.assertEqual(restored.skipped, 3)
t.assertEqual(restored:summary().count, 1002)
t.expect(restored.picked[focus[4].id])
t.expect(not restored.picked.a1 and not restored.picked[focus[1].id] and not restored.picked[focus[5].id])
restored:deselect()
local cleared = open()
t.assertEqual(next(cleared.picked), nil)
cleared:reconcile(library)
cleared:scroll(499, 1, -8)
cleared:reconcile(library, {a500 = true})
local last = open()
t.assertEqual(last.anchor[1], 498, "removing the last pair returns to the last surviving group")
t.assertEqual(last.groups[498][1].id, "a499")
local best, star = photo("best"), photo("star")
best.bytes, star.favorite = 900, true
last:start()
last:found({{photo("x"), best, photo("y")}, {star, photo("z")}, {photo("same1"), photo("same2")}}, 0)
t.assertEqual(last:summary().spare, 400 * 4, "one shot of every series stays")
last:pickExtras()
local extras = open().picked
t.expect(extras.x and extras.y and extras.z and extras.same2, "the rest is picked and saved")
t.expect(not (extras.best or extras.star or extras.same1), "the largest shot or the favorite is kept")
local f = assert(io.open(path, "wb"))
f:write("incomplete")
f:close()
t.assertEqual(#open().groups, 0, "an unreadable snapshot must not restore any picks")
t.expect(not io.open(path, "rb"))
os.exit(t.summary() and 0 or 1)
