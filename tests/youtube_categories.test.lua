_G.__headless = true
local t = require("TestKit")
local native = require("AppKitNative")
local ChannelFeeds = require("apps.youtube.services.ChannelFeeds")
local Categories = require("apps.youtube.helpers.Categories")
local Controller = require("apps.youtube.Controller")
local Fake = require("tests.support.youtube")

local requests = {}
local function http(request, done)
	local record = {request = request, done = done}
	table.insert(requests, record)
	return function() record.cancelled = true end
end
local feeds
local function entry(id, title, published, path)
	return '<entry><yt:videoId>' .. id .. '</yt:videoId><yt:channelId>UC-example</yt:channelId>'
		.. '<title>' .. title .. '</title><link rel="alternate" href="https://www.youtube.com/' .. (path or "watch?v=") .. id .. '"/>'
		.. '<author><name>Example &amp; Co</name></author><published>' .. published .. '</published>'
		.. '<media:group><media:thumbnail url="https://i.ytimg.com/video.jpg" /></media:group></entry>'
end
local function atom(...)
	return {status = 200, body = '<?xml version="1.0"?><feed xmlns:yt="https://youtube.test" xmlns:media="https://media.test">'
		.. table.concat({...}) .. '</feed>'}
end

-- The feeds of a topic's channels are one list, newest first.
local rows, failure
local preview
local function load()
	requests, rows, failure, feeds = {}, nil, nil, ChannelFeeds.new(http)
	return feeds:load({"UC-science", "UC-news"}, function(result, message) rows, failure = result, message end, function(part) preview = part end)
end
load()
t.assertEqual(#requests, 2, "each channel's public feed is asked")
t.expect(requests[1].request.url:find("channel_id=UC%-science") ~= nil)
requests[2].done(atom(entry("jNQXAC9IVRw", "Older", "2026-12-01")))
t.expect(rows == nil and preview[1].title == "Older", "the first channel is visible while another is pending")
requests[1].done(atom(entry("M7lc1UVf-VE", "Science &amp; space", "2026-12-03"),
	entry("aqz-KE-bpKQ", "A Short", "2026-12-04", "shorts/")))
t.expect(failure == nil and #rows == 2, "Shorts are left out")
t.expect(rows[1].title == "Science & space" and rows[2].title == "Older", "newest first, whichever answered first")
t.assertEqual(rows[1].channel, "Example & Co")
t.assertEqual(rows[1].thumbnail, "https://i.ytimg.com/video.jpg")

local cancel = load()
cancel()
t.expect(requests[1].cancelled and requests[2].cancelled, "leaving the page cancels the requests")
requests[1].done(atom(entry("M7lc1UVf-VE", "Late", "2026-12-03")))
requests[2].done(nil)
t.expect(rows == nil and failure == nil, "late replies change nothing")

load()
requests[1].done({status = 200, body = "<broken>"})
requests[2].done(nil)
t.expect(rows == nil and failure ~= nil, "when every feed fails the page says so")

local many = {}
for index = 1, 12 do many[index] = entry(string.format("%011d", index), "Video", "2026-12-01") end
load()
requests[1].done(atom(table.unpack(many)))
requests[2].done(nil)
t.expect(failure == nil and #rows == 8, "one feed is enough, and no channel fills the page")
requests = {}
feeds:load({"UC-science", "UC-news"}, function() end)
t.expect(#requests == 1 and requests[1].request.url:find("UC%-news"), "a fresh answer is kept for the next page; a failed one is not")

-- The pages.
local function window(account, tables, recommend)
	local fake = Fake.new({account = account, tables = tables})
	fake.recommend = recommend
	local charts = {}
	local app = Controller.new({
		popular = function(_, done)
			table.insert(charts, true)
			done({{id = "newsvideo01", title = "News", channel = "BBC", category = "News"}})
		end,
		http = function(_, done) done(atom(entry("M7lc1UVf-VE", "A launch", "2026-12-01"))) end,
		search = function(_, query, done) done({{id = "jNQXAC9IVRw", title = "Result for " .. query, channel = "A"}}) end,
		withPlaybackDetails = function(_, list, done)
			for _, video in ipairs(list) do
				video.duration, video.cardStats, video.likeProgress = "21:23", "221K · 4w ago", 0.5
			end
			done(list)
		end,
	}, fake.backend, {load = function() return {} end, loadHistory = function() return {} end, accepted = function() return true end})
	app:createWindow()
	return app.tabs[1], app, fake, charts
end
local function shown(tab) return tab.page.request:data({}) end
local function recommend()
	return {{id = "recommended", title = "For you", channelId = "UC-example", channel = "Example", thumbnail = ""}}
end

local tab, app, fake, charts = window({user = {id = "alice", anonymous = false, name = "Alice"}}, {}, recommend)
t.assertEqual(shown(tab).rows[1].id, "recommended", "Home recommends videos to a signed-in person")
t.expect(#charts == 0 and not tab.page.refs["category-news"], "and has no News, Music or Gaming rows")
for _, row in ipairs(tab.navigation.rows) do
	t.expect(row.id ~= "search" and row.id ~= "forYou", "Search and For You are not pages of their own")
end

-- The signed-in feed starts while history and the other tables are pending.
fake.hold = true
local sent = #fake.sent
app:loadAccount()
local waiting = fake.held
fake.held, fake.hold = {}, false
for index, reply in ipairs(waiting) do
	local url = fake.sent[sent + index].url
	if url:find("/preferences/", 1, true) or url:find("/video-dismissals/", 1, true) then
		reply()
	else
		table.insert(fake.held, reply)
	end
end
t.expect(not app.sync.ready and shown(tab).rows[1].id == "recommended", "signed-in Home precedes unrelated account data")
local executions = fake.executions
fake.release()
t.expect(app.sync.ready and fake.executions == executions, "completing sync leaves the feed in place")

-- Searching is part of Home.
local field = tab.toolbarRefs.query
native._textFieldTestInput(field, "hello")
tab:refresh()
t.assertEqual(field.stringValue, "hello", "drawing Home again keeps what is being typed")
t.expect(native._textFieldTestCommand(field, "submit"), "Return searches from Home")
t.assertEqual(shown(tab).rows[1].title, "Result for hello")
t.assertEqual(tab.toolbarRefs.query, field, "the field stays while the results replace the recommendations")
native._textFieldTestInput(field, "again")
native._textFieldTestCommand(field, "submit")
t.assertEqual(shown(tab).rows[1].title, "Result for again", "and searches again")
tab.actions.back()
t.assertEqual(field.stringValue, "hello", "Back shows the earlier search in the field")
tab.navigation.list:selectRow(0, false)
t.expect(tab.destination == "home" and field.stringValue == "", "Home in the sidebar leaves the results")
tab:show("search", {query = "hello"})
native._textFieldTestInput(field, "")
native._textFieldTestCommand(field, "submit")
t.assertEqual(tab.destination, "home", "and so does an empty search")

-- Categories.
tab.navigation.list:selectRow(1, false)
t.assertEqual(tab.destination, "categories")
t.assertEqual(#shown(tab).sections, 4, "the page starts with the first categories")
t.expect(tab.page.refs.shelfnews and tab.page.refs.shelfmusic and tab.page.actions["play-M7lc1UVf-VE"], "as shelves of videos that play")
t.assertEqual(shown(tab).sections[1].videos[1].duration, "21:23")
t.expect(tab.page.refs["likes-M7lc1UVf-VE"] ~= nil, "category shelves render the enriched cards")
local scroll = tab.page.refs.pageScroll
local function settle()
	for _ = 1, 3 do native._appkitLayout(tab.window); native._runLoopTick(0.001) end
end
settle()
local before = #shown(tab).sections
t.expect(before < #Categories, "shelves far below are not asked for")
settle()
t.assertEqual(#shown(tab).sections, before, "and a page left alone asks for nothing more")
scroll:scrollTo("bottom", false)
settle()
t.expect(#shown(tab).sections > before, "scrolling down brings the next ones")
for _ = 1, #Categories do scroll:scrollTo("bottom", false); settle() end
t.assertEqual(#shown(tab).sections, #Categories, "until every category is there")
tab.page.actions["category-space"]()
t.expect(tab.window.title == "Space" and tab.page.refs.pageHeading.text == "Space", "a heading opens its category")
t.expect(shown(tab).rows[1].title == "A launch" and tab.page.actions["play-M7lc1UVf-VE"], "whose videos play")
t.assertEqual(shown(tab).rows[1].cardStats, "221K · 4w ago", "the opened category also requests statistics")
t.assertEqual(tab.navigation.selected, "categories")
-- A failed shelf keeps its space above visible videos, and leaving cancels requests.
local asked = {}
app.services.feeds = {load = function(_, _, done)
	local request = {done = done}
	table.insert(asked, request)
	return function() request.cancelled = true end
end}
tab:request("categories"):forget()
tab.actions.categories()
t.expect(#asked == 4 and #shown(tab).sections == 4 and not tab.page.refs.shelfnews, "shelves are headed while they load")
local songs = {}
for index = 1, 5 do songs[index] = {id = "songsong00" .. index, title = "Song", channel = "KEXP"} end
songs[6] = {id = "songsong006", title = "Song", channel = "COLORS"}
asked[2].done(songs)
t.assertEqual(#shown(tab).sections[2].videos, 4, "one busy channel does not fill a shelf")
asked[1].done(nil, "Offline")
t.expect(shown(tab).sections[2].slug == "music" and tab.page.refs.shelfmusic, "a failure above Music keeps its position")
tab.actions.home()
t.expect(asked[3].cancelled and asked[4].cancelled, "leaving cancels the rest")
tab.actions.back()
t.assertEqual(#asked, 6, "and returning asks for them again")
for index = 5, 6 do asked[index].done(nil, "Offline") end
tab:request("categories").rows = {}
tab:request("categories").failures = {news = "Offline", music = "Offline", gaming = "Offline", film = "Offline"}
tab:refresh()
t.expect(shown(tab).state == "error" and shown(tab).message == "Offline", "with no shelf at all the page says why")
local count = #asked
tab.page.actions.retry()
t.expect(#asked == count + 4 and shown(tab).state == "results", "and Retry asks again")
app:closeTab(tab)

-- A guest has popular videos, until they say what they like.
local guest = {user = {id = "guest", anonymous = true}}
tab, app, fake, charts = window(guest, {}, recommend)
t.expect(#charts == 1 and fake.executions == 0 and tab.page.refs["category-news"], "a guest's Home is the popular rows")
-- A shelf spans its page: its first card starts at the page margin, and the
-- cards scroll under both margins instead of being cut off at them.
native._appkitLayout(tab.window)
local page, shelf = tab.page.refs.pageScroll.frameInWindow, tab.page.refs.shelf1
local frame, card = shelf.frameInWindow, shelf.documentView.subviews[1].frameInWindow
t.assertEqual(frame.origin.x, page.origin.x, "a shelf starts at the page's edge")
t.assertEqual(frame.size.width, page.size.width, "and reaches the other one")
t.assertEqual(card.origin.x - page.origin.x, tonumber(app.resources.pagePadding), "its first card keeps the page margin")
local home = shown(tab).sections
t.expect(#home < #Categories and home[3].slug == "film" and home[5].slug == "food", "guest Home starts with varied topics")
for _ = 1, 6 do tab.page.refs.pageScroll:scrollTo("bottom", false); settle() end
t.assertEqual(#shown(tab).sections, #Categories, "guest Home loads the entire catalog")
for _, topic in ipairs(Categories) do
	t.expect(tab.page.refs["category-" .. topic.slug], "Home links to " .. topic.title)
end
app:closeTab(tab)
tab, app = window(guest, {preferences = {{id = "p", historyEnabled = false, interests = {"Education"}}}}, recommend)
t.assertEqual(shown(tab).rows[1].id, "recommended", "a guest who chose interests is recommended videos")
app:closeTab(tab)

-- Playback verification can omit unavailable IDs and identify Shorts. Only
-- eligible cards enter the grid, even when a later batch fails.
do
	local candidates, lookups = {}, {}
	for i = 1, 10 do candidates[i] = {id = "video-" .. i, title = "Video " .. i, channelId = "UC-example"} end
	local user = {user = {id = "viewer", anonymous = false}}
	local page, controller = window(user, {}, function() return candidates end)
	controller.api.withPlaybackDetails = function(_, batch, reply)
		table.insert(lookups, {batch = batch, reply = reply})
	end
	page:show("home")
	t.expect(#shown(page).rows == 0 and #lookups[1].batch == 6, "the first batch is verified before display")
	lookups[1].reply({candidates[1], {id = candidates[2].id, isShort = true}, candidates[5]})
	local initial = shown(page).rows
	t.expect(#initial == 2 and initial[2].id == "video-5", "missing videos and Shorts never enter Home")
	t.expect(#lookups[2].batch == 4 and lookups[2].batch[1].id == "video-7", "verification skips already checked IDs")
	lookups[2].reply({candidates[8], candidates[10]})
	local final = shown(page).rows
	t.expect(#initial == 2 and #final == 4 and final[1] == initial[1] and final[2] == initial[2],
		"verified additions preserve the visible cards in place")
	page:show("home")
	lookups[3].reply({candidates[3]})
	lookups[4].reply(nil, "Offline")
	t.expect(shown(page).rows[1].id == "video-3" and shown(page).notice == "Offline", "a failed later batch keeps verified cards")
	controller:closeTab(page)
end

-- Following a topic puts its videos on Home, for a guest too.
local tables = {preferences = {{id = "p", historyEnabled = false, interests = {"Science & Technology"}}}}
tab, app, fake = window(guest, tables, recommend)
t.expect(#shown(tab).rows == 2 and shown(tab).rows[1].id == "recommended" and shown(tab).rows[2].title == "A launch",
	"Home alternates recommendations and the followed topics")
do
	local finish, details
	local original = app.services.recommendations
	app.services.recommendations = {load = function(_, done) finish = done end}
	local api = app.services.api
	local enrich = api.withPlaybackDetails
	api.withPlaybackDetails = function(_, rows, done) details = function() enrich(api, rows, done) end end
	tab:show("home")
	t.assertEqual(#shown(tab).rows, 0, "topics wait for verification")
	details()
	t.assertEqual(shown(tab).rows[1].title, "A launch", "verified topics appear before recommendations")
	finish(recommend())
	t.assertEqual(#shown(tab).rows, 1, "raw recommendations stay hidden")
	details()
	t.assertEqual(shown(tab).rows[1].title, "A launch", "the first card stays in place")
	t.assertEqual(shown(tab).rows[2].id, "recommended", "verified recommendations append")
	t.assertEqual(shown(tab).rows[1].duration, "21:23", "playback details update the mix")
	api.withPlaybackDetails, app.services.recommendations = enrich, original
end
tab.actions.openInterests()
t.assertEqual(tab.destination, "interests", "Home's toolbar opens the topics")
local cards = shown(tab).cards
t.expect(#cards == 9 and cards[1].title == "Science" and cards[2].title == "Technology" and cards[1].followed and not cards[3].followed,
	"followed topics lead, and an earlier, broader interest stands for its topics")
t.expect(cards[3].pictures[1] == "https://i.ytimg.com/video.jpg" and cards[3].channels == "Example & Co", "a topic is pictured by its videos")
tab.page.actions["follow-sports"]()
t.assertEqual(table.concat(tables.preferences[1].interests, ","), "Sports,Science,Technology", "Follow is saved at once")
t.expect(shown(tab).cards[1].title == "Science", "and no card moves")
tab.page.actions["topic-news"]()
t.expect(tab.destination == "category" and shown(tab).toolbar.followed == false, "a card opens its topic")
tab.page.actions.toggleTopic()
t.expect(shown(tab).toolbar.followed and tables.preferences[1].interests[1] == "News", "which can be followed there too")
fake.recommend = function() return {} end
tab.actions.home()
t.assertEqual(shown(tab).rows[1].title, "A launch", "topics alone fill Home")
fake.refuse = function(_, path) return path:find("executions") and "Offline" end
tab:show("home")
t.assertEqual(shown(tab).state, "results", "also when recommendations cannot be reached")
fake.refuse = nil
app:closeTab(tab)

-- The account page offers topics: many over a small library.
tab, app = window({user = {id = "alice", anonymous = false, name = "Alice", email = "a@example.com"}}, {}, recommend)
tab.actions.account()
t.expect(tab.page.refs.topics and tab.page.refs["library-interests"], "a new account's page is filled with topics")
tab.page.actions["follow-music"]()
t.expect(tab.page.request:data({}).cards[2].followed, "which it follows in place")
app:closeTab(tab)

os.exit(t.summary() and 0 or 1)
