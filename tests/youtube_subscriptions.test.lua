_G.__headless = true

local t = require("TestKit")
local ns = require("AppKit")
local native = require("AppKitNative")
local YouTube = require("apps.youtube.services.YouTube")
local Subscriptions = require("apps.youtube.services.Subscriptions")
local Controller = require("apps.youtube.Controller")
local Fake = require("tests.support.youtube")
local function shown(tab) return tab.page.request:data({}) end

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

local ids = {}
for i = 1, 51 do ids[i] = "channel" .. i end
local partial, complete
api:channels(ids, function(rows) complete = rows end, function(rows) partial = rows end)
httpCalls[3].done({status = 200, body = '{"items":[{"id":"channel1","snippet":{"title":"First"}}]}'})
t.expect(partial and not complete and httpCalls[4].request.url:find("id=channel51", 1, true), "channel pages advance by 50")
httpCalls[4].done({status = 200, body = '{"items":[{"id":"channel51","snippet":{"title":"Last"}}]}'})
t.expect(#partial == 1 and #complete == 2, "the preview stays stable as channels arrive")

local channels = {"one", "two", "three", "four", "five", "six", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "seven"}
local function subscribed() return channels end
local lookups = 0
local uploadRequests, pages = {}, {}
local feedAPI = {

	uploadPlaylists = function(_, ids, done)
		lookups = lookups + 1
		done(ids)
	end,
	withPlaybackDetails = function(_, rows, done)
		done(rows)
	end,
	uploads = function(_, playlist, done)
		local request = {playlist = playlist, done = done}
		table.insert(uploadRequests, request)
		return function() request.cancelled = true end
	end,
}
local feed = Subscriptions.new(feedAPI, subscribed)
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
	if index == 1 then
		t.expect(preview and #preview == 1 and not rows, "the first upload is shown immediately")
	elseif index == 3 then
		t.assertEqual(preview[1].id, "00000000001", "newer replies never displace a visible upload")
		t.expect(rows == nil, "the preview arrives before the full refresh")
		local stop = feed:load(function() error("cancelled subscriber received the final feed") end,
			function(current) t.assertEqual(current, preview, "new tabs share the preview in flight") end)
		stop()
	end
end
t.assertEqual(#rows, 13, "the feed includes subscribed channels")
t.assertEqual(rows[1].id, "00000000001")
t.expect(notice ~= nil and not second, "partial failures are reported and cancelled listeners stay cancelled")
feed:load(function(cached) t.assertEqual(cached, rows, "tabs share a single cached feed") end)
t.assertEqual(lookups, 1, "the channels' playlists are looked up once for every listener")
feed.cache.time = feed.cache.time - 301
local refreshed = false
local stopRefresh = feed:load(function() refreshed = true end,
	function() error("expired rows must be verified before redisplay") end)
t.expect(not refreshed, "a stale cache still starts the refresh")
stopRefresh()
t.assertEqual(feed.cache.rows, rows, "cancelling the refresh preserves the recent feed")
channels = {"one", "two"}
local old, lookedUp = #uploadRequests, lookups
local abandon = feed:load(function() error("cancelled request published results") end)
abandon()
t.expect(uploadRequests[old + 1].cancelled, "closing the last listener cancels the HTTP requests")
t.assertEqual(lookups, lookedUp + 1, "a feed asked for other channels drops what it kept and asks again")

-- A prolific channel cannot fill the preview before other channels answer.
do
	local uploads, checked, latest = {}, {}, {}
	local mixed = Subscriptions.new({
		uploadPlaylists = function(_, batch, reply) reply(batch) end,
		uploads = function(_, id, reply)
			local function video(n)
				return {id = id .. "-" .. n, channelId = id, publishedAt = tostring(n), isShort = n == 3}
			end
			reply({video(3), video(2), video(1)})
		end,
		withPlaybackDetails = function(_, batch, reply)
			for _, video in ipairs(batch) do checked[video.id] = true end
			reply(batch)
		end,
	}, function() return ids end)
	local function check(rows)
		local seen = {}
		for i, row in ipairs(rows) do
			assert(checked[row.id] and not row.isShort and not seen[row.channelId])
			assert(not latest[i] or latest[i] == row)
			seen[row.channelId] = true
		end
		latest = rows
	end
	mixed:load(function(rows) check(rows); uploads = rows end, check)
	t.expect(#uploads == 50 and uploads[1].id == "channel1-2", "50 distinct channels, falling back past Shorts")
end

local backend = Fake.new({tables = {subscriptions = {{id = "one", channelId = "subscribed-channel"}}}}).backend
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
local library = {load = function() return {} end, accepted = function() return true end, loadHistory = function() return {} end}
local app = Controller.new(browseAPI, backend, library)
local window = app:createWindow()
local tab = app.tabs[1]
t.assertEqual(window.title, "Home")
t.assertEqual(#shown(tab).sections, 2)
t.assertEqual(tab.page.refs["category-news"].accessibilityLabel, "See all News videos")
t.expect(tab.page.refs.shelf1 and tab.page.refs.shelf2, "multiple categories get individual shelves")
native._invokeAction(tab.navigation.footer.refs.accountButton)
t.assertEqual(tab.destination, "account", "the sidebar opens Account in the content pane")
local charts = 0
local popular = browseAPI.popular
browseAPI.popular = function(...) charts = charts + 1; return popular(...) end
tab.actions.back()
t.expect(tab.destination == "home" and charts == 0, "Back returns to the Home feed it already had")
tab.actions.subscriptions()
t.assertEqual(window.title, "Subscriptions")
t.assertEqual(shown(tab).rows[1].title, upload.title)
tab.actions.searchPage()
tab.actions.submitSearch("submit", {stringValue = "lua"})
t.assertEqual(window.title, "lua", "a search is titled by what was searched for")
t.assertEqual(shown(tab).rows[1].title, "Search result")
tab.navigation.list:selectRow(0, false)
t.expect(tab.destination == "home" and charts == 2, "sidebar Home asks for the public charts again")
t.expect(window:workspaceState().hasSidebarToggle, "Home keeps the native sidebar toggle")
t.assertEqual(window.toolbar.items[1].subitems[2].itemIdentifier, "back")
t.assertEqual(window.toolbar.items[2].itemIdentifier, "lua-objc.sidebarTrackingSeparator")
browseAPI.popular = function(_, done) done({{id = "kXYiU_JCYtU", title = "Music clip", category = "Music"}}) end
tab.actions.home()
t.expect(tab.page.refs.shelf1 and tab.page.refs["category-music"] and not tab.page.refs.shelf2,
	"a lone chart keeps one navigable category shelf")
t.assertEqual(window.title, "Home", "Home keeps its native title with a single category")
tab.actions.subscriptions()
t.assertEqual(tab.navigation.selected, "subscriptions", "Subscriptions opens that destination")
t.expect(not tab.page.refs.resultsHeading, "the uploads grid does not repeat the sidebar title")
os.exit(t.summary() and 0 or 1)
