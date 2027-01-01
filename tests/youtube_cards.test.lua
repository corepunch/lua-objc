_G.__headless = true

local t = require("TestKit")
local ns = require("AppKit")
local xml = require("ui.xml")
local VideoFormat = require("apps.youtube.helpers.VideoFormat")
local resources = xml.loadResources("apps/youtube/resources.xml")

local function findLabel(view, text)
	if view.className == "LuaLabel" and view.text == text then return view end
	for _, child in ipairs(view.subviews) do
		local label = findLabel(child, text)
		if label then return label end
	end
end

do
	local row = {id = "stats", title = "Example", duration = "21:23", channel = "Channel", views = 221000, likes = 11050, publishedAt = "2026-12-04"}
	VideoFormat.cardMetadata(row, {year = 2027, month = 1, day = 1})
	t.assertEqual(row.likeProgress, 0.5)
	local card, refs = xml.renderFile("apps/youtube/views/components/VideoCard.etlua", {
		video = row, resources = resources, actions = {["play-stats"] = function() end},
	}, ns)
	card.size = ns.Size(220, 187)
	card:layout(220)
	t.expect(findLabel(card, "21:23") ~= nil, "grid cards show duration without a flag")
	t.assertEqual(refs["likes-stats"].thickness, 2.25)
	t.assertEqual(refs["likes-stats"].doubleValue, 0.5)
	t.expect(findLabel(card, "221K · 4w ago") ~= nil)
	local shelf = xml.renderFile("apps/youtube/views/components/VideoShelf.etlua", {
		section = {videos = {row}}, index = 1, resources = resources, actions = {["play-stats"] = function() end},
	}, ns)
	t.expect(findLabel(shelf, "21:23") and findLabel(shelf, "221K · 4w ago"), "shelves use the same video card")
	local mark = require("apps.youtube.models.VideoMarks")
	require("data.model").bind({})
	local saved = mark:nextMark(row)
	mark:apply(saved)
	local history = require("apps.youtube.models.WatchHistory")
	history:replace(history:visited(row))
	for _, rows in ipairs({mark:bookmarks(), history:recent()}) do
		local item = VideoFormat.localCards(rows)[1]
		t.assertEqual(item.publishedAt, row.publishedAt)
		t.assertEqual(item.likeProgress, 0.5)
	end
	row.likes = nil
	VideoFormat.cardMetadata(row, {year = 2027, month = 1, day = 1})
	t.expect(row.likeProgress == nil)
end

local function metadataFrames(title)
	local card = xml.renderFile("apps/youtube/views/components/VideoCard.etlua", {
		video = {id = "test", title = title, channel = "Test Channel"},
		resources = resources,
		actions = {["play-test"] = function() end},
	}, ns)
	t.assertEqual(card.pointerStyle, "link", "the whole video card uses the pointing hand")
	card.size = ns.Size(220, 187)
	card:layout(220)
	return assert(findLabel(card, title)).frame, assert(findLabel(card, "Test Channel")).superview.frame
end

local shortTitle, shortChannel = metadataFrames("Short title")
local longTitle, longChannel = metadataFrames("A longer video title that wraps onto a second line")
t.expect(longTitle.size.height > shortTitle.size.height, "the long title wraps")
t.assertEqual(shortChannel.origin.y - longChannel.origin.y, longTitle.size.height - shortTitle.size.height,
	"the channel moves down by just the added title line")

os.exit(t.summary() and 0 or 1)
