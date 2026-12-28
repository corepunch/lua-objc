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
	video("under100", 99999999, 2.9), video("exact100", 100000000, 3),
	video("exact1GB", 1000000000, 60), video("over1GB", 1000000001, 60.1),
	video("exact3GB", 3000000000, 10), video("over3GB", 3000000001, 9.99),
	video("exact5GB", 5000000000, 600), video("over5GB", 5000000001, 601),
	video("shortFavorite", nil, 1, true), asset("exact10MB", {bytes = 10000000}),
	asset("over10MB", {bytes = 10000001}),
})
t.assertEqual(ids(thresholds:group("mediumVideos")), "exact100,exact1GB", "100 MB and 1 GB are inclusive")
t.assertEqual(ids(thresholds:group("over1GB")), "over1GB,exact3GB,over3GB,exact5GB,over5GB", "1 GB cutoff is strict")
t.assertEqual(ids(thresholds:group("over3GB")), "over3GB,exact5GB,over5GB", "3 GB cutoff is strict")
t.assertEqual(ids(thresholds:group("over5GB")), "over5GB", "5 GB cutoff is strict")
t.assertEqual(ids(thresholds:group("tinyClips")), "under100", "3 seconds is strict and favorites are excluded")
t.assertEqual(ids(thresholds:group("clips")), "under100,exact100,over3GB,shortFavorite", "10 seconds is strict")
t.assertEqual(ids(thresholds:group("longVideos")), "over1GB,exact5GB,over5GB", "60 seconds is strict")
t.assertEqual(ids(thresholds:group("veryLong")), "over5GB", "600 seconds is strict")
t.assertEqual(ids(thresholds:group("largePhotos")), "over10MB", "10 MB cutoff is strict")
t.assertEqual(Library.byID.over3GB.minimum, 3, "large video categories have minimum membership")
t.assertEqual(Library.byID.over5GB.minimum, 3, "largest video category has minimum membership")
t.assertEqual(Library.byID.similar.minimum, 2, "similar shots category requires two candidates")
local rules = {}
for _, rule in ipairs(Library.rules) do
	t.assertEqual(rules[rule.id], nil, "unique category ID " .. rule.id)
	rules[rule.id] = true
	t.assertEqual(#thresholds:group(rule.id), thresholds.stats[rule.id].count, "group matches count for " .. rule.id)
end

local function cutoff(year)
	return os.time({year = year, month = 2, day = 28, hour = 12})
end

local dated = Library.new(now)
local two, three, five = cutoff(2022), cutoff(2021), cutoff(2019)
t.assertEqual(dated.dates.two, two, "leap day clamps to February 28 in 2022")
t.assertEqual(dated.dates.three, three, "leap day clamps to February 28 in 2021")
t.assertEqual(dated.dates.five, five, "leap day clamps to February 28 in 2019")
local ninetyDays = now - 90 * 86400
dated:apply({done = true, items = {
	asset("undated"), asset("newer", {date = two + 1}), asset("atTwo", {date = two, modified = two}),
	asset("beforeThree", {date = three + 1}), asset("atThree", {date = three, modified = three}),
	asset("beforeFive", {date = five + 1, modified = now}), asset("atFive", {date = five}),
	asset("recentlyAdded", {date = five, modified = five, added = now}),
	asset("oldFavorite", {date = five, modified = five, favorite = true}),
	asset("at90", {date = ninetyDays, screenshot = true}),
	asset("olderScreen", {date = ninetyDays - 1, screenshot = true}),
	asset("archiveVideo", {date = two, video = true, duration = 60, bytes = 100000000}),
	asset("oldRecording", {date = five, video = true, duration = 60, screenRecording = true}),
	asset("starRecording", {date = five, video = true, duration = 60, screenRecording = true, favorite = true}),
	asset("undatedRecording", {video = true, duration = 60, screenRecording = true}),
	asset("live1", {live = true}), asset("live2", {live = true, bytes = 6000000}),
}})
t.assertEqual(ids(dated:group("archive2")), "atTwo,beforeThree", "2–3 year interval boundaries")
t.assertEqual(ids(dated:group("archive3")), "atThree,beforeFive", "3–5 year interval boundaries")
t.assertEqual(ids(dated:group("archive5")), "atFive,recentlyAdded", "5+ years excludes favorites")
t.assertEqual(ids(dated:group("unchanged")), "atThree", "unchanged uses capture, modification and added dates")
t.assertEqual(ids(dated:group("oldScreens")), "olderScreen", "90 days is strict")
t.assertEqual(ids(dated:group("oldRecordings")), "oldRecording", "recordings need a date and exclude favorites")
t.assertEqual(ids(dated:group("archiveVideo")), "archiveVideo", "archive videos have inclusive dates and sizes")
t.assertEqual(ids(dated:group("live", "size")), "live2,live1", "Live Photos sort by size")
t.assertEqual(ids(dated:group("similar")), "newer,atTwo,beforeThree,atThree,beforeFive,atFive,recentlyAdded,oldFavorite",
	"similar candidates are dated camera photos")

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
t.assertEqual(incremental.stats.over5GB.count, 3, "a measurement can add an asset to a category")
t.assertEqual(incremental.checked, 3)
t.assertEqual(incremental.scanning, false)
incremental:apply({items = {video("pending", 1000000000, 40, true)}, checked = 3, done = true})
t.assertEqual(incremental.highlights[1].id, "leader", "removed recommendation falls back to remaining eligible file")
t.assertEqual(ids(incremental.highlights), "leader", "favorite replacement removes highlight")
t.assertEqual(incremental.stats.over5GB.count, 2, "replacement can remove an asset from a category")
t.assertEqual(incremental.stats.all.bytes, 16000000000, "replace measured bytes instead of double counting")

local covers = snapshot({video("first", 6000000000), video("second", 7000000000)})
covers:apply({items = {video("first", 1000000000)}, checked = 2, done = true})
t.assertEqual(covers.stats.over3GB.cover.id, "second", "shared cover stays in its own category")

os.exit(t.summary() and 0 or 1)
