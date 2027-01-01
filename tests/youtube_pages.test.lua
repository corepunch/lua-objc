-- Video Browser's pages are routes (apps/youtube/pages): a window asks the
-- page for its data and draws it, and a page of videos asks YouTube only
-- when what it wants differs from what it last asked for.
_G.__headless = true
local t = require("TestKit")
local Controller = require("apps.youtube.Controller")
local Fake = require("tests.support.youtube")

local function shown(tab) return tab.page.request:data({}) end
local function location(tab) return tab.history[tab.position] end
local function hasText(view, text)
	if view.className == "LuaLabel" and view.stringValue == text then return true end
	for _, child in ipairs(view.subviews) do
		if hasText(child, text) then return true end
	end
	return false
end

local searches, pending = {}, {}
local api = {
	popular = function(_, done) done({{id = "newsvideo01", title = "News", category = "News"}}) end,
	search = function(_, query, done, early)
		table.insert(searches, query)
		local request = {done = done, early = early}
		table.insert(pending, request)
		return function() request.cancelled = true end
	end,
	channels = function(_, ids, done)
		local rows = {}
		for _, id in ipairs(ids) do table.insert(rows, {id = id, title = "Channel " .. id}) end
		done(rows)
	end,
	uploadPlaylists = function(_, ids, done) done(ids) end,
	uploads = function(_, playlist, done) done({{id = "upload-" .. playlist, title = "Upload", publishedAt = "2026-12-01"}}) end,
	withPlaybackDetails = function(_, rows, done) done(rows) end,
	videos = function(_, ids, done)
		local rows = {}
		for _, id in ipairs(ids) do table.insert(rows, {id = id, title = "Saved " .. id}) end
		done(rows)
	end,
}
local function answer(index, titles)
	local rows = {}
	for _, title in ipairs(titles) do table.insert(rows, {id = title, title = title}) end
	pending[index].done(rows)
end
local fake = Fake.new({tables = {
	subscriptions = {{id = "s1", channelId = "UC-one"}},
	["subscription-groups"] = {{id = "g1", name = "Learning", channelIds = {"UC-one"}}},
	playlists = {{id = "p1", name = "Lessons"}},
	["playlist-items"] = {{id = "i1", playlistId = "p1", videoId = "savedvideo1", createdAt = "2026-12-01"}},
}})
local library = {load = function() return {} end, accepted = function() return true end, loadHistory = function() return {} end,
	save = function() return true end, saveHistory = function() return true end}
local app = Controller.new(api, fake.backend, library)

-- The account's rows arrive later: a page of them waits, then is drawn.
fake.hold = true
app:createWindow()
local tab = app.tabs[1]
t.assertEqual(location(tab), "/home", "a window starts on the manifest's startup page")
local function releaseTable(name)
	for index, request in ipairs(fake.sent) do
		if request.url:find("/tables/" .. name .. "/rows", 1, true) then
			fake.held[index]()
			fake.held[index] = function() end
			return
		end
	end
	error("Missing table " .. name)
end
releaseTable("preferences")
t.expect(not app.sync.ready and shown(tab).sections[1].slug == "news", "Home appears before unrelated tables arrive")
tab:show("playlists")
t.assertEqual(shown(tab).state, "loading", "a library page waits for the account's rows")
t.expect(tab.page.refs.pageStatus ~= nil and tab.page.refs.libraryRows == nil)
releaseTable("video-dismissals")
releaseTable("playlists")
t.expect(not app.sync.ready and shown(tab).state == "results", "playlist names need no playlist items or history")
releaseTable("subscriptions")
tab:show("subscriptions")
t.expect(not app.sync.ready and shown(tab).rows[1].id == "upload-UC-one", "subscriptions need only channel IDs")
tab:show("playlists")
fake.release()
t.assertEqual(shown(tab).state, "results", "and is drawn when they are in, without being asked")
t.expect(tab.page.refs.libraryRows ~= nil and tab.page.actions["playlist-p1"] ~= nil)

-- A search is asked once per visit; Back and Forward show the answer again.
tab:show("search", {query = "lua"})
t.expect(shown(tab).state == "loading" and #searches == 1)
tab:show("search", {query = "lua"})
t.assertEqual(#searches, 1, "a request already out for the same rows is left to finish")
answer(1, {"lua-one", "lua-two"})
t.expect(shown(tab).state == "results" and tab.page.refs.videos ~= nil, "the answer draws the page")
tab:show("search", {query = "swift"})
answer(2, {"swift-one"})
t.assertEqual(shown(tab).rows[1].id, "swift-one")
tab.actions.back()
t.expect(location(tab) == "/search/lua" and shown(tab).rows[1].id == "lua-one" and #searches == 2,
	"Back shows the earlier search without sending it again")
tab.actions.forward()
t.expect(shown(tab).rows[1].id == "swift-one" and #searches == 2, "and Forward the later one")
tab:show("home")
tab:show("search", {query = "swift"})
t.assertEqual(#searches, 3, "a search opened anew is sent again")
answer(3, {"swift-new"})
t.assertEqual(shown(tab).rows[1].id, "swift-new")

-- Leaving a page cancels what it was waiting for; returning asks again.
tab:show("search", {query = "rust"})
tab:show("home")
t.expect(pending[4].cancelled, "a page that goes cancels its request")
tab.actions.back()
t.assertEqual(#searches, 5, "and Back to a search that never answered sends it")
answer(5, {"rust-one"})
t.assertEqual(shown(tab).rows[1].id, "rust-one")
pending[4].done({{id = "stale", title = "Stale"}})
t.assertEqual(shown(tab).rows[1].id, "rust-one", "an answer nobody waits for changes nothing")

-- Each window has its own pages.
local other = app:newTab(tab)
other:show("search", {query = "go"})
t.expect(shown(other).state == "loading" and shown(tab).rows[1].id == "rust-one",
	"a search in one window leaves the other's alone")
t.expect(tab:request("search") ~= other:request("search"), "the windows build their pages apart")
local search = pending[#pending]
search.early({{id = "partial", title = "First match"}})
t.expect(other.page.refs.videos and shown(other).rows[1].id == "partial", "preview renders a usable grid")
search.done(nil, "Metadata unavailable")
t.expect(shown(other).state == "results" and shown(other).notice == "Metadata unavailable",
	"a late failure keeps the visible results and reports the error")
app:closeTab(other)

-- A search that fails is named Search, not after the words searched for.
tab:show("search", {query = "broken"})
pending[#pending].done(nil, "YouTube is unreachable.")
t.expect(shown(tab).state == "error" and hasText(tab.page.refs.pageStatus, "Search Unavailable"),
	"a failed search says Search is unavailable")
t.expect(not hasText(tab.page.refs.pageStatus, "broken Unavailable"))

-- A playlist's page: the saved items are the model's, YouTube names them.
local videos, finish = api.videos
api.videos = function(self, ids, done, early)
	if #ids == 0 then return done({}) end
	finish = function() videos(self, ids, done) end
	early({{id = ids[1], title = "First saved video"}})
end
tab:show("playlist", {playlist = "p1"})
t.expect(tab.page.refs.videos and shown(tab).rows[1].title == "First saved video", "saved videos appear before completion")
api.videos = videos
finish()
t.expect(tab.window.title == "Lessons" and shown(tab).rows[1].id == "savedvideo1")
t.assertEqual(tab.navigation.selected, "playlists", "a playlist belongs to Playlists in the sidebar")
tab:show("playlist", {playlist = "gone"})
t.expect(shown(tab).state == "error" and shown(tab).message:find("no longer exists", 1, true) ~= nil,
	"a playlist that is gone says so")

-- A group's page follows the group: delete it and the page says it is gone.
tab:show("group", {group = "g1"})
t.expect(tab.window.title == "Learning" and shown(tab).rows[1].id == "upload-UC-one")
t.assertEqual(tab.navigation.selected, "channels")
fake.tables["subscription-groups"] = {}
app:loadAccount()
t.expect(shown(tab).state == "error" and shown(tab).message:find("no longer exists", 1, true) ~= nil,
	"a group deleted elsewhere is gone here once the account's rows are read again")

-- The account's rows failed to load: library pages say why and Retry reads them again.
fake.refuse = function() return "Appwrite is unreachable." end
app:loadAccount()
tab:show("channels")
t.expect(shown(tab).state == "error" and shown(tab).message == "Appwrite is unreachable.")
tab:show("home")
t.assertEqual(shown(tab).state, "results", "what YouTube shows everyone needs no account")
tab:show("channels")
fake.refuse = nil
tab.page.actions.retry()
t.expect(shown(tab).state == "results" and tab.page.actions["channel-UC-one"] ~= nil, "Retry loads the account's rows again")
-- Each subscribed channel gets its own shelf, fetched in scroll-sized batches.
local feeds = {}
app.services.feeds = {load = function(_, ids, done)
	feeds[ids[1]] = done
end}
for i = 1, 5 do
	table.insert(fake.tables.subscriptions, {id = "extra" .. i, channelId = "UC-" .. i})
end
app:loadAccount()
t.expect(#shown(tab).rows == 4 and feeds["UC-1"] and not feeds["UC-5"], "only visible channels request uploads")
feeds["UC-1"]({{id = "firstupload", title = "First", channel = "Channel", thumbnail = ""}})
t.expect(tab.page.refs.shelf1 and tab.page.actions["play-firstupload"], "the first playable shelf precedes slower channels")
local first = shown(tab).rows
tab.page.actions.more()
t.expect(#first == 4 and #shown(tab).rows == 6 and feeds["UC-5"], "scrolling appends a new batch without changing the prior snapshot")
feeds["UC-5"]({{id = "laterupload", title = "Later", channel = "Channel", thumbnail = ""}})
t.expect(tab.page.refs.shelf1 and tab.page.refs.shelf5, "earlier shelves remain visible after paging")
app:closeTab(tab)
os.exit(t.summary() and 0 or 1)
