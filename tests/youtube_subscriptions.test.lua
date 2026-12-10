_G.__headless = true

local t = require("TestKit")
local ns = require("AppKit")
local native = require("AppKitNative")
local YouTube = require("apps.youtube.services.YouTube")
local Subscriptions = require("apps.youtube.services.Subscriptions")
local Controller = require("apps.youtube.Controller")

local httpCalls = {}
local function http(request, done)
	table.insert(httpCalls, {request = request, done = done})
end
local api = YouTube.new(http, ns.json_parse, "test-key")
local upload
api:uploads("playlist", function(rows) upload = rows[1] end)
t.expect(httpCalls[1].request.url:find("playlistId=playlist", 1, true))
httpCalls[1].done({status = 200, body = [[
	{"items":[{"contentDetails":{"videoId":"M7lc1UVf-VE","videoPublishedAt":"2026-12-01T10:00:00Z"},"snippet":{"title":"New video","videoOwnerChannelTitle":"Creator"}}]}
]]})
t.assertEqual(upload.publishedAt, "2026-12-01T10:00:00Z")
t.assertEqual(upload.channel, "Creator")
local playlists
api:uploadPlaylists({"first", "second"}, function(rows) playlists = rows end)
httpCalls[2].done({status = 200, body = [[
	{"items":[{"id":"second","contentDetails":{"relatedPlaylists":{"uploads":"second-uploads"}}},
	{"id":"first","contentDetails":{"relatedPlaylists":{"uploads":"first-uploads"}}}]}
]]})
t.assertEqual(table.concat(playlists, ","), "first-uploads,second-uploads",
	"upload requests preserve the order of the subscriptions")

local connections = 0
local auth = {list = function(_, _, done)
	connections = connections + 1
	local rows = {}
	for _, id in ipairs({"one", "two", "three", "four", "five", "six", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "seven"}) do table.insert(rows, {channelId = id}) end
	done(rows)
end}
local uploadRequests, pages = {}, {}
local feedAPI = {

	uploadPlaylists = function(_, channels, done) done(channels) end,
	withPlaybackDetails = function(_, rows, done)
		done(rows)
	end,
	uploads = function(_, playlist, done)
		local request = {playlist = playlist, done = done}
		table.insert(uploadRequests, request)
		return function() request.cancelled = true end
	end,
}
local feed = Subscriptions.new(feedAPI, auth)
local rows, notice, preview, second
feed:load(function(result, _, message) rows, notice = result, message end,
	function(current) preview = current end)
local cancel = feed:load(function() second = true end, function() second = true end)
t.assertEqual(#uploadRequests, 12, "playlist requests have a bounded concurrency")
cancel()
for index, request in ipairs(uploadRequests) do
	if request.playlist == "eight" then
		request.done(nil, "One playlist is unavailable.")
	else
		local id = request.playlist == "seven" and 7 or index
		request.done({{id = string.format("%011d", id), publishedAt = ("2026-12-%02dT10:00:00Z"):format(id)}})
	end
	if index == 3 then
		t.assertEqual(preview[1].id, "00000000003", "the preview sorts the available videos newest first")
		t.expect(rows == nil, "the preview arrives before the full refresh")
		local stop = feed:load(function() error("cancelled subscriber received the final feed") end,
			function(current) t.assertEqual(current, preview, "new tabs share the preview in flight") end)
		stop()
	end
end
t.assertEqual(#rows, 13, "the feed includes subscribed channels")
t.assertEqual(rows[1].id, "00000000013")
t.expect(notice ~= nil and not second, "partial failures are reported and cancelled listeners stay cancelled")
feed:load(function(cached) t.assertEqual(cached, rows, "tabs share a single cached feed") end)
t.assertEqual(connections, 1)
feed.cache.time = feed.cache.time - 301
local refreshed = false
local stopRefresh = feed:load(function() refreshed = true end,
	function(current) t.assertEqual(current, rows, "expired results stay visible while the feed updates") end)
t.expect(not refreshed, "a stale cache still starts the refresh")
stopRefresh()
t.assertEqual(feed.cache.rows, rows, "cancelling the refresh preserves the recent feed")
feed:invalidate()
local old = #uploadRequests
local abandon = feed:load(function() error("cancelled request published results") end)
abandon()
t.expect(uploadRequests[old + 1].cancelled, "closing the last listener cancels the HTTP requests")

local account = {user = {id = "fixture", anonymous = true}}
local backend = {account = account, rows = {list = function(_, name, _, done)
	done(name == "subscriptions" and {{id = "one", channelId = "subscribed-channel"}} or {})
end}, client = {call = function() end}}
function backend:start(done) done(self.account.user) end
local browseAPI = {
	popular = function(_, done) done({
		{id = "aqz-KE-bpKQ", title = "News clip", category = "News"},
		{id = "kXYiU_JCYtU", title = "Music clip", category = "Music"},
	}) end,
	uploadPlaylists = function(_, _, done) done({"subscribed-uploads"}) end,
	uploads = function(_, _, done) done({upload}) end,
	withPlaybackDetails = function(_, rows, done) done(rows) end,
	search = function(_, _, done) done({{id = "aqz-KE-bpKQ", title = "Search result"}}) end,
}
local library = {load = function() return {} end, loadHistory = function() return {} end}
local app = Controller.new(browseAPI, backend, library)
local window = app:createWindow()
local tab = app.tabs[1]
t.assertEqual(tab.page:data().heading, "Popular on YouTube")
t.assertEqual(#tab.page:data().sections, 2)
t.assertEqual(tab.results.refs["category-news"].accessibilityLabel, "See all News videos")
t.expect(tab.results.refs.shelf1 and tab.results.refs.shelf2, "multiple categories get individual shelves")
native._invokeAction(tab.navigation.footer.refs.accountButton)
t.assertEqual(tab.page.destination, "account", "the sidebar opens Account in the content pane")
tab.actions.back()
t.assertEqual(tab.page.feed, "popular", "Back returns to the cached public Home feed")
tab.actions.subscriptions()
t.assertEqual(tab.page:data().heading, "Subscriptions")
t.assertEqual(tab.page:data().rows[1].title, upload.title)
tab.actions.search("submit", {stringValue = "lua"})
t.assertEqual(tab.page:data().heading, "Results for “lua”")
tab.navigation.list:selectRow(0, false)
t.assertEqual(tab.page.feed, "popular", "sidebar Home opens the public charts")
t.expect(window:workspaceState().hasSidebarToggle, "Home keeps the native sidebar toggle")
t.assertEqual(window.toolbar.items[#window.toolbar.items].itemIdentifier, "back")
browseAPI.popular = function(_, done) done({{id = "kXYiU_JCYtU", title = "Music clip", category = "Music"}}) end
tab.actions.home()
t.expect(tab.results.refs.shelf1 and tab.results.refs["category-music"] and not tab.results.refs.shelf2,
	"a lone chart keeps one navigable category shelf")
t.assertEqual(window.title, "Home", "Home keeps its native title with a single category")
tab.actions.subscriptions()
t.assertEqual(tab.navigation.selected, "subscriptions", "Subscriptions opens that destination")
t.expect(not tab.results.refs.resultsHeading, "the uploads grid does not repeat the sidebar title")
os.exit(t.summary() and 0 or 1)
