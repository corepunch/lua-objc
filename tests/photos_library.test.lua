local t = require("TestKit")
local Library = require("apps.photos.models.Library")

local now = os.time({year = 2024, month = 2, day = 29, hour = 12})
local function asset(id, fields)
	local item = {id = id, width = 2160, height = 3840, duration = 0}
	for key, value in pairs(fields or {}) do item[key] = value end
	return item
end

local function video(id, bytes, duration, favorite)
	return asset(id, {video = true, bytes = bytes, duration = duration or 40, favorite = favorite, date = 0})
end

local function ids(items)
	local result = {}
	for _, item in ipairs(items) do table.insert(result, item.id) end
	return table.concat(result, ",")
end

local function snapshot(items)
	local library = Library.new(now)
	library:apply({items = items, checked = #items, done = true})
	return library
end

local library = snapshot({
	asset("cloud"), video("star", 8000000000, 40, true), video("4K", 6000000000),
	asset("A", {bytes = 500, date = 0, screenshot = true}),
	asset("B", {bytes = 500, date = 3, favorite = true, screenshot = true}),
	asset("C", {bytes = 500, date = 0, screenshot = true}),
	asset("D", {bytes = 500, date = 0, screenshot = true}),
})
t.assertEqual(library.highlights[1].id, "4K", "recommend the largest file outside favorites")
t.assertEqual(ids(library.highlights), "4K,A,C", "highlight top three measured non-favorites")
t.assertEqual(library.stats.ultra.count, 2, "portrait videos qualify as 4K")
t.assertEqual(library.stats.photos.count, 5, "uncounted bytes do not exclude an asset")
t.assertEqual(library.stats.all.known, 6, "count measured assets")
t.assertEqual(library.stats.all.bytes, 14000002000, "sum exact sizes")
t.assertEqual(library.stats.screens.bytes, 2000, "categories sum independently")
t.assertEqual(ids(library:group("all", "size")), "star,4K,A,B,C,D,cloud", "unknown sizes sort last")
t.assertEqual(ids(library:group("all", "newest")), "B,4K,A,C,D,star,cloud", "sort newest first with stable ties")
t.assertEqual(ids(library:group("all", "oldest")), "4K,A,C,D,star,B,cloud", "undated files sort last")
t.assertEqual(ids(library:group("all", "duration")), "4K,star,A,B,C,D,cloud", "duration ties sort by ID")
t.assertEqual(library.scanning, false, "completed scan settles")
t.assertEqual(snapshot({video("fav", 1, 0, true), asset("unknown")}).highlights[1], nil, "no eligible recommendation")

library:apply({items = {asset("A", {favorite = true, bytes = 500})}, done = true})
t.assertEqual(ids(library.highlights), "4K,C,D", "replacing a highlight brings the fourth candidate into view")

local thresholds = snapshot({
	video("everyday", 99999999, 10), video("large", 100000000, 3), video("clip", 99999999, 9.99),
	video("unmeasured", nil, 40), video("unmeasuredClip", nil, 1), video("noDuration", 5, 0),
	asset("recording", {video = true, duration = 4, bytes = 900000000, screenRecording = true}),
})
t.assertEqual(ids(thresholds:group("largeVideos")), "large", "100 MB is inclusive and recordings are apart")
t.assertEqual(ids(thresholds:group("everydayVideos")), "everyday,unmeasured,noDuration", "every other video has a group")
t.assertEqual(ids(thresholds:group("clips")), "clip,unmeasuredClip", "10 seconds is strict")
t.assertEqual(ids(thresholds:group("recordings")), "recording")
t.assertEqual(Library.byID.similar.minimum, 2, "similar shots category requires two candidates")
local rules = {}
for _, rule in ipairs(Library.rules) do
	t.assertEqual(rules[rule.id], nil, "unique category ID " .. rule.id)
	rules[rule.id] = true
	t.assertEqual(#thresholds:group(rule.id), thresholds.stats[rule.id].count, "group matches count for " .. rule.id)
end

local dated = Library.new(now)
local two = os.time({year = 2022, month = 2, day = 28, hour = 12})
t.assertEqual(dated.dates.two, two, "leap day clamps to February 28 in 2022")
dated:apply({done = true, items = {
	asset("undated"), asset("newer", {date = two + 1}), asset("atTwo", {date = two}), asset("older", {date = two - 1}),
	asset("oldFavorite", {date = two, favorite = true}), asset("oldScreen", {date = two, screenshot = true}),
	video("oldVideo", 5), asset("live1", {live = true, date = two}), asset("live2", {live = true, bytes = 6000000}),
}})
t.assertEqual(ids(dated:group("olderPhotos")), "atTwo,older", "older photos leave out favorites, screenshots and Live Photos")
t.assertEqual(ids(dated:group("live", "size")), "live2,live1", "Live Photos sort by size")
t.assertEqual(ids(dated:group("similar")), "newer,atTwo,older,oldFavorite,live1", "similar candidates are dated camera photos")
for _, library in ipairs({thresholds, dated}) do
	for _, m in ipairs(library.items) do
		local found = 0
		for section = 1, 2 do
			for _, rule in ipairs(Library.sections[section][2]) do
				if rule.id ~= "similar" and rule.matches(m, library.dates) then found = found + 1 end
			end
		end
		t.expect(found <= 1 and (found == 1 or not m.video), m.id .. " is counted once")
	end
end

local incremental = Library.new(now)
local pending = video("pending")
local leader = video("leader", 6000000000)
local favorite = video("favorite", 9000000000, 40, true)
incremental:apply({items = {pending, leader, favorite}, checked = 2})
t.assertEqual(incremental.checked, 2)
t.assertEqual(incremental.scanning, true)
t.assertEqual(incremental.highlights[1].id, "leader")
t.assertEqual(ids(incremental.highlights), "leader", "highlights append measured candidates")
incremental:apply({items = {video("pending", 8000000000)}, checked = 3, done = true})
t.assertEqual(incremental.highlights[1].id, "pending", "new measurement updates recommendation")
t.assertEqual(ids(incremental.highlights), "pending,leader", "replacement reorders highlights")
t.assertEqual(incremental:get("leader"), leader, "unchanged records retain identity")
t.assertEqual(incremental.stats.all.count, 3, "incremental measurements replace existing records")
t.assertEqual(incremental.stats.all.known, 3)
t.assertEqual(incremental.stats.all.bytes, 23000000000)
t.assertEqual(incremental.stats.largeVideos.count, 3, "a measurement can add an asset to a category")
t.assertEqual(incremental.checked, 3)
t.assertEqual(incremental.scanning, false)
incremental:apply({items = {video("pending", 90000000, 40, true)}, checked = 3, done = true})
t.assertEqual(incremental.highlights[1].id, "leader", "removed recommendation falls back to remaining eligible file")
t.assertEqual(ids(incremental.highlights), "leader", "favorite replacement removes highlight")
t.assertEqual(incremental.stats.largeVideos.count, 2, "replacement can remove an asset from a category")
t.assertEqual(incremental.stats.all.bytes, 15090000000, "replace measured bytes instead of double counting")

local covers = snapshot({video("first", 6000000000), video("second", 7000000000)})
covers:apply({items = {video("first", 90000000)}, checked = 2, done = true})
t.assertEqual(covers.stats.largeVideos.cover.id, "second", "shared cover stays in its own category")

os.exit(t.summary() and 0 or 1)
