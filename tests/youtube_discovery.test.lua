_G.__headless = true
local t = require("TestKit")
local Discovery = require("apps.youtube.services.Discovery")

local requests = {}
local topics = {{title = "Science · Example", channel = "UC-science"}, {title = "News · Example", channel = "UC-news"}}
local feed = Discovery.new(function(request, done)
	local record = {request = request, done = done}
	table.insert(requests, record)
	return function() record.cancelled = true end
end, topics)
local function atom(id, title)
	return '<?xml version="1.0"?><feed xmlns:yt="https://youtube.test" xmlns:media="https://media.test">'
		.. '<entry><yt:videoId>' .. id .. '</yt:videoId><yt:channelId>UC-example</yt:channelId>'
		.. '<title>' .. title .. '</title><author><name>Example &amp; Co</name></author>'
		.. '<media:group><media:thumbnail url="https://i.ytimg.com/video.jpg" /></media:group></entry></feed>'
end
local rows, failure, preview
feed:load(function(result, message) rows, failure = result, message end, function(result) preview = result end)
t.assertEqual(#requests, 2, "each topic requests its own public YouTube feed")
t.expect(requests[1].request.url:find("channel_id=UC%-science") ~= nil, "the feed uses the selected channel")
requests[2].done({status = 200, body = atom("jNQXAC9IVRw", "News")})
t.expect(rows == nil and preview[1].title == "News", "an available topic appears while the other is loading")
requests[1].done({status = 200, body = atom("M7lc1UVf-VE", "Science &amp; space")})
t.assertEqual(#rows, 2)
t.assertEqual(rows[1].title, "Science & space", "the feed decodes XML entities")
t.assertEqual(rows[1].topic, topics[1].title, "feed order is independent of response order")
t.assertEqual(rows[1].channel, "Example & Co")
t.assertEqual(rows[1].thumbnail, "https://i.ytimg.com/video.jpg")
t.assertEqual(rows[2].topic, topics[2].title)
t.expect(failure == nil)

requests = {}
local stopped = false
local cancel = feed:load(function() stopped = true end)
cancel()
t.expect(requests[1].cancelled and requests[2].cancelled, "leaving Search cancels both requests")
requests[1].done({status = 200, body = atom("M7lc1UVf-VE", "Late")})
requests[2].done(nil)
t.expect(not stopped, "late replies do not redraw a page that was left")

requests = {}
feed:load(function(result, message) rows, failure = result, message end)
requests[1].done({status = 200, body = "<broken>"})
requests[2].done(nil)
t.expect(rows == nil and failure ~= nil, "failed feeds report an error")

local many = {}
for index = 1, 8 do
	table.insert(many, '<entry><yt:videoId>' .. string.format('%011d', index)
		.. '</yt:videoId><title>Video</title></entry>')
end
requests = {}
feed:load(function(result, message) rows, failure = result, message end)
requests[1].done({status = 200, body = '<feed>' .. table.concat(many) .. '</feed>'})
requests[2].done(nil)
t.expect(failure == nil and #rows == 6, "a partial feed failure keeps up to six videos from the available topic")

local Controller = require("apps.youtube.Controller")
local native = require("AppKitNative")
local fake = require("tests.support.youtube").new()
local api = {
	popular = function(_, done) done({}) end,
	http = function(_, done) done({status = 200, body = atom("M7lc1UVf-VE", "A recent video")}) end,
	search = function(_, _, done) done({{id = "jNQXAC9IVRw", title = "Search result"}}) end,
}
local library = {load = function() return {} end, loadHistory = function() return {} end,
	accepted = function() return true end}
local app = Controller.new(api, fake.backend, library)
app:createWindow()
local tab = app.tabs[1]
tab.navigation.list:selectRow(0, false)
t.assertEqual(tab.destination, "search", "Search is the first sidebar destination")
t.assertEqual(tab.navigation.selected, "search", "the Search page is selected")
local data = tab.page.request:data({})
t.assertEqual(data.state, "results")
t.assertEqual(#data.sections, 4, "Search displays each topic feed")
t.expect(tab.page.refs.shelf1 and tab.page.refs.shelf2 and tab.page.refs.shelf3 and tab.page.refs.shelf4,
	"the topic feeds render as native video shelves")
-- A shelf spans its page: its first card starts at the page margin, and the
-- cards scroll under both margins instead of being cut off at them.
native._appkitLayout(tab.window)
local page, shelf = tab.page.refs.pageScroll.frameInWindow, tab.page.refs.shelf1
local frame, card = shelf.frameInWindow, shelf.documentView.subviews[1].frameInWindow
t.assertEqual(frame.origin.x, page.origin.x, "a shelf starts at the page's edge")
t.assertEqual(frame.size.width, page.size.width, "and reaches the other one")
t.assertEqual(card.origin.x - page.origin.x, tonumber(app.resources.pagePadding), "its first card keeps the page margin")
t.assertEqual(data.rows[1].title, "A recent video")
t.expect(tab.page.actions["play-M7lc1UVf-VE"] ~= nil, "feed videos have the normal playback action")
native._textFieldTestInput(tab.toolbarRefs.query, "hello")
t.expect(native._textFieldTestCommand(tab.toolbarRefs.query, "submit"), "the search field submits on Return")
t.expect(tab.page.refs.videos ~= nil and tab.page.request:data({}).rows[1].title == "Search result",
	"submitting replaces the suggestions with search results")
app:closeTab(tab)

os.exit(t.summary() and 0 or 1)
