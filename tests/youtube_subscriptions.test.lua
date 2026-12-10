_G.__headless = true

local t = require("TestKit")
local ns = require("AppKit")
local native = require("AppKitNative")
local YouTube = require("apps.youtube.services.YouTube")
local GoogleAccount = require("apps.youtube.services.GoogleAccount")
local Subscriptions = require("apps.youtube.services.Subscriptions")
local Controller = require("apps.youtube.Controller")

local httpCalls = {}
local function http(request, done)
	table.insert(httpCalls, {request = request, done = done})
end
local api = YouTube.new(http, ns.json_parse)
local profile
api:channel("channel-token", function(value) profile = value end)
t.expect(httpCalls[1].request.url:find("mine=true", 1, true))
t.assertEqual(httpCalls[1].request.headers.Authorization, "Bearer channel-token")
t.assertEqual(httpCalls[1].request.headers["X-Goog-Api-Key"], nil)
httpCalls[1].done({status = 200, body = [[
	{"items":[{"id":"UCfixture","snippet":{"title":"My YouTube Channel","thumbnails":{"medium":{"url":"https://example.com/photo.jpg"}}}}]}
]]})
t.assertEqual(profile.name, "My YouTube Channel")
t.assertEqual(profile.picture, "https://example.com/photo.jpg")
t.expect(profile.channel, "the native account label identifies a channel")
local upload
api:uploads("channel-token", "playlist", function(rows) upload = rows[1] end)
t.expect(httpCalls[2].request.url:find("playlistId=playlist", 1, true))
httpCalls[2].done({status = 200, body = [[
	{"items":[{"contentDetails":{"videoId":"M7lc1UVf-VE","videoPublishedAt":"2026-12-01T10:00:00Z"},"snippet":{"title":"New video","videoOwnerChannelTitle":"Creator"}}]}
]]})
t.assertEqual(upload.publishedAt, "2026-12-01T10:00:00Z")
t.assertEqual(upload.channel, "Creator")
local playlists
api:uploadPlaylists("channel-token", {"first", "second"}, function(rows) playlists = rows end)
httpCalls[3].done({status = 200, body = [[
	{"items":[{"id":"second","contentDetails":{"relatedPlaylists":{"uploads":"second-uploads"}}},
	{"id":"first","contentDetails":{"relatedPlaylists":{"uploads":"first-uploads"}}}]}
]]})
t.assertEqual(table.concat(playlists, ","), "first-uploads,second-uploads",
	"upload requests preserve the order of the subscriptions")

local connections = 0
local auth = {readYouTube = function(_, done) connections = connections + 1; done("token") end}
local uploadRequests, pages = {}, {}
local feedAPI = {
	subscriptions = function(_, token, page, done)
		t.assertEqual(token, "token")
		table.insert(pages, page or "first")
		done(page and {"seven", "one"} or {"one", "two", "three", "four", "five", "six", "eight",
			"nine", "ten", "eleven", "twelve", "thirteen", "fourteen"},
			nil, not page and "next" or nil)
	end,
	uploadPlaylists = function(_, _, channels, done) done(channels) end,
	withPlaybackDetails = function(_, rows, done, token)
		t.assertEqual(token, "token", "subscription video details share the read-only credential")
		done(rows)
	end,
	uploads = function(_, _, playlist, done)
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
t.assertEqual(table.concat(pages, ","), "first,next")
t.assertEqual(#rows, 13, "the feed includes subsequent subscription pages")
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

local inactive, authenticated = false, false
local account = {
	hasYouTubeAccess = function() return authenticated end,
	signIn = function(_, done) authenticated = true; done(profile) end,
	readYouTube = function(_, done) done("channel-token") end,
	signOut = function() authenticated = false; inactive = true; return true end,
}
local browseAPI = {
	popular = function(_, done) done({}) end,
	subscriptions = function(_, _, _, done) done({"subscribed-channel"}) end,
	uploadPlaylists = function(_, _, _, done) done({"subscribed-uploads"}) end,
	uploads = function(_, _, _, done) done({upload}) end,
	withPlaybackDetails = function(_, rows, done) done(rows) end,
	search = function(_, _, done) done({{id = "aqz-KE-bpKQ", title = "Search result"}}) end,
}
local library = {load = function() return {} end, loadHistory = function() return {} end}
local app = Controller.new(browseAPI, account, library)
local window = app:createWindow()
local tab = app.tabs[1]
t.assertEqual(tab.page:data().heading, "Popular on YouTube")
native._invokeAction(tab.navigation.footer.refs.accountButton)
t.assertEqual(tab.page:data().heading, "Subscriptions")
t.assertEqual(tab.page:data().rows[1].title, upload.title)
local function accountItem()
	return tab.navigation.footer.refs.accountButton
end
t.assertEqual(accountItem().accessibilityLabel, "My YouTube Channel, YouTube channel")
tab.actions.search("submit", {stringValue = "lua"})
t.assertEqual(tab.page:data().heading, "Results for “lua”")
tab.navigation.list:selectRow(0, false)
t.assertEqual(tab.page:data().heading, "Subscriptions", "sidebar Home opens subscriptions when connected")
t.assertEqual(#window.toolbar.items, 1, "Home keeps only the navigation controls")
t.assertEqual(window.toolbar.items[1].itemIdentifier, "history")
tab.actions.search("submit", {stringValue = "lua"})
native._invokeAction(accountItem())
t.expect(inactive, "signing out clears the connection")
t.assertEqual(tab.page:data().heading, "Results for “lua”", "account changes preserve a tab's search")
tab.actions.browse()
t.assertEqual(tab.page:data().heading, "Popular on YouTube")

native._invokeAction(accountItem())
tab.actions.subscriptions()
t.assertEqual(tab.navigation.selected, "subscriptions")
native._invokeAction(accountItem())
t.assertEqual(tab.navigation.selected, "home", "sign-out leaves the protected subscriptions destination")
t.assertEqual(tab.page:data().heading, "Popular on YouTube")

local stored, authCalls, browserURL, authorized = {}, {}
local clientFile = "tests/fixtures/youtube/desktop-client.json"
local platform = {
	json_parse = ns.json_parse, _jsonEncode = ns._jsonEncode,
	SessionCookies = {
		get = function(entry) return stored[entry] end,
		set = function(entry, value) stored[entry] = value; return true end,
	},
	http = function(request, done) table.insert(authCalls, {request = request, done = done}) end,
	authorizeBrowser = function(url, done) browserURL, authorized = url, done end,
}
local restoreReads = {}
GoogleAccount.new({json_parse = ns.json_parse, SessionCookies = {get = function(entry)
	table.insert(restoreReads, entry)
end}}):restore(function(identity) t.assertEqual(identity, nil) end)
t.assertEqual(#restoreReads, 1, "signed-out startup leaves the OAuth client credential alone")
t.assertEqual(restoreReads[1], GoogleAccount.sessionEntry)
local google = GoogleAccount.new(platform, clientFile, function(token, done)
	t.assertEqual(token, "fixture-token")
	done(profile)
end)
local identity
google:signIn(function(result) identity = result end)
t.expect(browserURL:find("youtube.readonly", 1, true), "only read-only YouTube permission is requested")
authorized("code", "verifier", "http://127.0.0.1:7777/oauth/callback")
authCalls[1].done({status = 200, body = ns._jsonEncode({
	access_token = "fixture-token", refresh_token = "fixture-refresh",
	scope = "openid " .. GoogleAccount.youtubeScope,
})})
t.assertEqual(identity, profile, "YouTube identity takes precedence over Google profile")
google:readYouTube(function(token) t.assertEqual(token, "fixture-token") end)
local resumed = GoogleAccount.new(platform, clientFile, function(_, done) done(profile) end)
resumed:restore(function(result) identity = result end)
authCalls[2].done({status = 200, body = '{"access_token":"refreshed"}'})
t.expect(resumed:hasYouTubeAccess(), "refresh responses without a scope keep the original grant")
t.assertEqual(identity, profile)

os.exit(t.summary() and 0 or 1)
