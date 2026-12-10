_G.__headless = true

local t = require("TestKit")
local ns = require("AppKit")
local native = require("AppKitNative")
local Controller = require("apps.youtube.Controller")
local GoogleAccount = require("apps.youtube.services.GoogleAccount")
local YouTube = require("apps.youtube.services.YouTube")
local WebPage = require("ui.webpage")

local originalGetenv, originalCredentialGet = os.getenv, ns.Credentials.get
local keyOverride
os.getenv = function(name)
	if name == "YOUTUBE_API_KEY" then return keyOverride end
	return originalGetenv(name)
end
ns.Credentials.get = function() error("public API access must not read Keychain") end
t.assertEqual(YouTube.configured().apiKey, nil, "a checkout without a key is unconfigured")
keyOverride = "fixture-env-key"
t.assertEqual(YouTube.configured().apiKey, keyOverride, "the shell supplies the development key")
os.getenv, ns.Credentials.get = originalGetenv, originalCredentialGet

local function rightEdge(view)
	local frame = view.frameInWindow
	return frame.origin.x + frame.size.width
end

local function findLabel(view, text)
	if view.className == "LuaLabel" and view.text == text then return view end
	for _, child in ipairs(view.subviews) do
		local label = findLabel(child, text)
		if label then return label end
	end
end

local function toolbarItem(tab, identifier)
	for _, item in ipairs(tab.window.toolbar.items) do
		if item.itemIdentifier == identifier then return item end
	end
	error("Missing toolbar item " .. identifier)
end

local function menuItem(menuTitle, itemTitle)
	for _, menu in ipairs(native._mainMenuSnapshot().menus) do
		if menu.title == menuTitle then
			for _, item in ipairs(menu.items) do
				if item.title == itemTitle then return item end
			end
		end
	end
	error("Missing menu item " .. itemTitle)
end

local function selectSidebar(tab, destination)
	local rows = {home = 0, search = 1, subscriptions = 2, history = 4, bookmarks = 5}
	tab.navigation.list:selectRow(assert(rows[destination]), false)
end

local queued = {}
local function http(request, done)
	if request.url:find("part=contentDetails&id=", 1, true) then
		done({status = 200, body = [[
			{"items":[
				{"id":"M7lc1UVf-VE","contentDetails":{"duration":"PT10M"}},
				{"id":"jNQXAC9IVRw","contentDetails":{"duration":"PT19S"}},
				{"id":"aqz-KE-bpKQ","contentDetails":{"duration":"PT3M"},"player":{"embedWidth":"360","embedHeight":"640"}}
			]}
		]]})
		return
	end
	local call = {request = request, done = done}
	table.insert(queued, call)
	return function() call.cancelled = true end
end

local api = YouTube.new(http, ns.json_parse, "test")
api.popular = function(_, done) done({}) end
api.videoDetails = function(_, _, done) done({description = "The first line.\nMore about the clip."}) end
api.comments = function(_, _, _, _, done)
	done({{id = "test-comment", author = "@GoogleDevelopers", text = "@sectionSize", likes = 1, replyCount = 0}})
end
local signInDone
local fakeAccount = {signIn = function(_, done) signInDone = done end}
local savedMarks = {}
local savedHistory = {}
local fakeLibrary = {
	load = function() return savedMarks end,
	save = function(_, rows) savedMarks = rows; return true end,
	loadHistory = function() return savedHistory end,
	saveHistory = function(_, rows) savedHistory = rows; return true end,
}
local app = Controller.new(api, fakeAccount, fakeLibrary)
local setMainMenu = native._setMainMenu
local appIconPath
native._setMainMenu = function(name, menus, helpTopics, iconPath)
	appIconPath = iconPath
	return setMainMenu(name, menus, helpTopics, iconPath)
end
app:createWindow()
native._setMainMenu = setMainMenu
t.assertEqual(appIconPath, "apps/youtube/assets/AppIcon.icns", "Video Browser supplies its Dock icon on launch")
t.expect(ns.Image{path = appIconPath}.image ~= nil, "AppKit can load the generated icon")
local first = app.tabs[1]
t.assertEqual(#first.window.toolbar.items, 1, "Home shows only navigation")
local browseBack, browseForward = table.unpack(toolbarItem(first, "history").subitems)
t.expect(not browseBack.enabled and not browseForward.enabled, "navigation starts disabled with no history")
t.expect(not menuItem("Video", "Bookmark").enabled, "video commands are disabled on Home")
t.assertEqual(menuItem("File", "New Search Tab").keyEquivalent, "t")
local sidebar = first.navigation.list
t.expect(not sidebar.drawsBackground and not sidebar.contentView.drawsBackground,
	"the list lets the native translucent sidebar show through")
local sidebarTable = sidebar.documentView
t.assertEqual(sidebarTable.rowSizeStyle, -1, "the sidebar follows the macOS row size preference")
sidebarTable.rowSizeStyle = 1
local small = native._tableCell(sidebar, 0, 0).imageView.frame.size.width
sidebarTable.rowSizeStyle = 3
local large = native._tableCell(sidebar, 0, 0).imageView.frame.size.width
t.expect(small > 0 and large > small, "larger sidebar rows use larger symbols")
sidebarTable.rowSizeStyle = -1
local function accountButton(tab) return tab.navigation.footer.refs.accountButton end
t.assertEqual(first.navigation.selected, "home", "the source list starts on Home")
t.assertEqual(accountButton(first).accessibilityLabel, "Sign in with Google")
t.expect(first.results.refs.youtubeAttribution == nil, "empty results show no attribution badge")
t.assertEqual(first.player, nil, "launch has no WebView")
t.assertEqual(first.page:data().state, "empty", "launch opens the browse page")
t.expect(not first.window.tabGroup.tabBarVisible, "the native tab bar is hidden in a single-tab window")
selectSidebar(first, "search")
t.assertEqual(first.page:data().state, "idle", "the sidebar opens a dedicated Search page")
t.assertEqual(#queued, 0, "opening Search alone does not spend quota")
local queryField = first.searchField
t.assertEqual(#first.window.toolbar.items, 2, "Search shows navigation and the search field")
t.assertEqual(toolbarItem(first, "youtubeSearch").searchField, queryField, "Search is hosted in a native search toolbar item")
t.expect(not native._textFieldTestCommand(queryField, "moveDown"), "native search keeps other key commands")
native._textFieldTestInput(queryField, "  café & sound  ")
t.expect(native._textFieldTestCommand(queryField, "submit"), "Return submits the sidebar's Search page")
t.assertEqual(toolbarItem(first, "youtubeSearch").searchField, queryField, "submitting keeps the native Search field mounted")
t.assertEqual(first.page:data().state, "loading")
t.assertEqual(first.window.titleVisibility, 1, "the native search window hides its title bar text")
t.assertEqual(first.window.title, "café & sound", "the search tab keeps its title")
t.expect(first.results.refs.videos == nil, "loading has no cards")
t.expect(queued[1].request.url:find("q=caf%C3%A9%20%26%20sound", 1, true))
t.expect(not queued[1].request.url:find("test", 1, true), "key stays out of the URL")
t.assertEqual(queued[1].request.headers["X-Goog-Api-Key"], "test")

first.page:submit("café & sound")
t.assertEqual(#queued, 1, "duplicate pending submissions share the request")
first.page:submit("new query")
t.expect(queued[1].cancelled, "new search cancels the old request")
queued[1].done({status = 200, body = '{"items":[]}'})
t.assertEqual(first.page:data().state, "loading", "stale reply ignored")
queued[2].done({status = 200, body = [[
	{"items":[
		{"id":{"videoId":"M7lc1UVf-VE"},"snippet":{"title":"Cats &amp; dogs &#x1F431;","channelTitle":"AB","thumbnails":{"medium":{"url":"https://i.ytimg.com/vi/M7lc1UVf-VE/mqdefault.jpg"}}}},
		{"id":{"videoId":"M7lc1UVf-VE"},"snippet":{"title":"Duplicate"}},
		{"id":{"videoId":"jNQXAC9IVRw"},"snippet":{"title":"Me at the zoo"}},
		{"id":{"videoId":"aqz-KE-bpKQ"},"snippet":{"title":"Short portrait video"}},
		{"id":{"videoId":"invalid/URL"},"snippet":{"title":"Bad ID"}}
	]}
]]})
t.assertEqual(first.page:data().state, "results")
t.assertEqual(#first.page:data().rows, 3, "YouTube results keep short and portrait videos")
t.assertEqual(first.page:data().rows[2].id, "jNQXAC9IVRw", "Me at the zoo is not hidden")
t.assertEqual(first.page:data().rows[2].duration, "0:19", "short videos retain duration metadata")
t.assertEqual(first.page:data().rows[1].title, "Cats & dogs 🐱")
t.assertEqual(first.page:data().rows[1].thumbnail, "https://i.ytimg.com/vi/M7lc1UVf-VE/mqdefault.jpg")
local count, created = native._lazyCollectionStats(first.results.refs.videos)
t.assertEqual(count, 3, "all returned videos are in the native collection")
t.expect(not first.results.refs.videos.drawsBackground, "the grid inherits the window background")
t.assertEqual(first.results.refs.youtubeAttribution.accessibilityLabel, "Developed with YouTube, browse videos",
	"the visible grid has a clickable attribution badge")
t.assertEqual(created, 0, "offscreen cards are lazy")
first.window:layout(first.window.size.width)
t.assertSize(first.results.refs.youtubeAttribution, 200, 40, "the results badge uses the larger artwork")
t.assertEqual(rightEdge(first.results.refs.pageScroll), rightEdge(first.window.contentView),
	"the page scroll view reaches the window's trailing edge")
t.expect(first.results.refs.videos.scrollDisabled, "the grid leaves scrolling to the whole page")
t.assertEqual(native._testScrollWheel(first.results.refs.videos, -2, 0, true), first.results.refs.pageScroll,
	"scrolling the grid scrolls the heading on the same page")
t.assertEqual(tonumber(app.resources.gridMinimumColumnWidth), 300,
	"desktop browse uses a larger thumbnail width")
t.assertEqual(first.player, nil, "search results use no WebView")

native._performMainMenuItem("File", "New Search Tab")
local second = assert(app.tabs[2], "New Search Tab opens a search tab")
t.assertEqual(second.page:data().state, "empty")
second.page:submit("nothing")
queued[3].done({status = 200, body = '{"items":[]}'})
t.assertEqual(second.page:data().state, "empty")
t.assertEqual(first.page:data().state, "results", "second tab preserves the first tab")
second.page:submit("quota")
queued[4].done({status = 403, body = '{"error":{"errors":[{"reason":"quotaExceeded"}]}}'})
t.assertEqual(second.page:data().state, "error")
t.expect(second.page:data().message:find("quota", 1, true) ~= nil)
second.page:submit("offline")
queued[5].done(nil, "private transport details")
t.expect(second.page:data().message:find("connection", 1, true) ~= nil)
second.page:submit("pending")
second.window:close()
t.expect(queued[6].cancelled, "closing a tab cancels its request")
queued[6].done(nil)
t.assertEqual(#app.tabs, 1)

local originalLoad = WebPage.loadURL
local navigations = {}
WebPage.loadURL = function(_, url, headers)
	table.insert(navigations, {url = url, headers = headers})
end
first.page:data().actions["play-M7lc1UVf-VE"]()
local player = assert(first.player)
t.assertEqual(player.window, first.window, "clicking a result plays it in the current window")
t.assertEqual(#app.tabs, 1, "watching keeps one document open")
t.expect(not first.window.tabGroup.tabBarVisible, "watching keeps the single document tab bar hidden")
t.assertEqual(#player.refs.watchScroll.superview.subviews, 1, "the native watch pane contains only its scroll view")
local watchBack, watchForward = table.unpack(toolbarItem(player, "history").subitems)
t.expect(watchBack.enabled and not watchForward.enabled,
	"only Back is enabled on the watch page")
local share = toolbarItem(player, "share")
t.assertEqual(player.window.toolbar.items[#player.window.toolbar.items], share, "Share sits at the trailing edge")
t.assertEqual(share.shareURL.absoluteString, YouTube.watchURL(player.video.id), "Share carries the playing video's URL")
local like, dislike = table.unpack(toolbarItem(player, "rating").subitems)
t.expect(like.enabled and dislike.enabled, "video ratings are available when watching")
t.assertEqual(player.window.titleVisibility, 0, "the video window shows its native toolbar title")
t.assertEqual(player.window.title, "Cats & dogs 🐱", "the toolbar shows the video title")
t.assertEqual(player.window.subtitle, "AB", "the toolbar shows the video channel")
local web = assert(player.content.refs.web)
t.assertEqual(player.footer.refs.youtubeAttribution.accessibilityLabel, "Developed with YouTube, browse videos",
	"the video footer has a clickable attribution badge")
t.expect(player.footer.refs.watchLink == nil, "the embedded player provides its own YouTube link")
t.assertEqual(accountButton(first).accessibilityLabel, "Sign in with Google")
local previousSearchText = first.searchField.stringValue
native._invokeAction(accountButton(first))
t.expect(signInDone ~= nil, "the sidebar account button starts sign-in")
signInDone({name = "Example viewer", picture = "https://example.com/avatar.png"})
t.assertEqual(accountButton(first).accessibilityLabel, "Example viewer, Google account")
t.assertEqual(first.searchField.stringValue, previousSearchText, "the account update keeps the existing search field")
t.assertEqual(first.page:data().state, "results", "sign-in keeps the search results")
native._invokeAction(accountButton(first))
t.assertEqual(accountButton(first).accessibilityLabel, "Sign in with Google", "sign-out refreshes the search sidebar")
for _, size in ipairs({ns.Size(620, 330), ns.Size(1000, 660), ns.Size(1200, 420), ns.Size(850, 850)}) do
	player.window.size = size
	player.window:layout(size.width)
	t.assertSize(player.footer.refs.youtubeAttribution, 200, 40, "the playback badge stays readable while resizing")
	local view = web.frame.size
	t.expect(view.width > 0 and math.abs(view.width * 9 - view.height * 16) < 0.01,
		("the player fits 16:9 at %dx%d"):format(size.width, size.height))
	t.expect(math.abs(view.width - player.refs.watchScroll.contentSize.width) < 0.01,
		"the player fills the watch pane without an inset")
	t.expect(view.height >= 200, "the embedded player keeps its minimum viewport")
	local pane, videoFrame = player.refs.watchScroll.frameInWindow, web.frameInWindow
	t.expect(math.abs(pane.origin.y + pane.size.height - videoFrame.origin.y - videoFrame.size.height) <= 1,
		"the video starts at the top of the native scroll pane")
end

local browserURL, authorize, receivedProfile, accountError
local cancelled = false
local requests = {}
local google = GoogleAccount.new({
	json_parse = ns.json_parse,
	_jsonEncode = ns._jsonEncode,
	authorizeBrowser = function(url, done)
		browserURL, authorize = url, done
		return function() cancelled = true end
	end,
	http = function(request, done)
		table.insert(requests, {request = request, done = done})
	end,
})
local function complete(profile, message) receivedProfile, accountError = profile, message end
google:signIn(complete)
t.expect(accountError:find("Google sign-in is unavailable", 1, true), "identify missing OAuth configuration")
local cookies = {}
google.clientFile = "tests/fixtures/youtube/desktop-client.json"
google.platform.SessionCookies = {
	get = function(entry) return cookies[entry] end,
	set = function(entry, value) cookies[entry] = value; return true end,
	remove = function(entry) cookies[entry] = nil; return true end,
}
local stop = google:signIn(complete)
t.expect(browserURL:find("scope=openid%20profile", 1, true), "request only identity and profile")
t.expect(browserURL:find("access_type=offline", 1, true), "request a refresh token for the next launch")
t.expect(not browserURL:find("desktop-secret", 1, true), "the browser never receives the client secret")
authorize("test+/code", "test_verifier", "http://127.0.0.1:1234/oauth/callback")
t.assertEqual(requests[1].request.url, "https://oauth2.googleapis.com/token")
t.expect(requests[1].request.body:find("code=test%2B%2Fcode", 1, true))
t.expect(requests[1].request.body:find("code_verifier=test_verifier", 1, true))
requests[1].done({status = 200, body = '{"access_token":"sample-token","refresh_token":"fixture-refresh"}'})
t.assertEqual(requests[2].request.headers.Authorization, "Bearer sample-token")
requests[2].done({status = 200, body = '{"sub":"123","name":"Example","picture":"https://example.com/avatar.png"}'})
t.assertEqual(receivedProfile.picture, "https://example.com/avatar.png")
t.assertEqual(receivedProfile.name, "Example")
t.assertEqual(receivedProfile.access_token, nil, "only profile information reaches the controller")
t.assertEqual(accountError, nil)
local cookieName = "youtube-test-" .. tostring({}):match("0x(%x+)")
t.expect(ns.SessionCookies.set(cookieName, "fixture;value=é"), "Foundation stores an app-only cookie")
t.assertEqual(ns.SessionCookies.get(cookieName), "fixture;value=é")
t.expect(ns.SessionCookies.set(cookieName, "renewed"))
t.assertEqual(ns.SessionCookies.get(cookieName), "renewed", "rotation replaces the cookie")
t.expect(ns.SessionCookies.remove(cookieName))
t.assertEqual(ns.SessionCookies.get(cookieName), nil, "sign-out deletes the cookie")
local storedSession = ns.json_parse(cookies[GoogleAccount.sessionEntry])
t.assertEqual(storedSession.refresh, "fixture-refresh")
t.assertEqual(storedSession.access_token, nil, "only the refresh token persists")
local reopened = GoogleAccount.new(google.platform, google.clientFile)
reopened:restore(complete)
t.expect(requests[3].request.body:find("grant_type=refresh_token", 1, true), "restore releases no browser flow")
requests[3].done({status = 200, body = '{"access_token":"new-access"}'})
t.assertEqual(requests[4].request.headers.Authorization, "Bearer new-access")
requests[4].done({status = 200, body = '{"sub":"123","name":"Example","picture":"https://example.com/new-avatar.png"}'})
t.assertEqual(receivedProfile.picture, "https://example.com/new-avatar.png")
reopened:restore(complete)
requests[5].done(nil)
t.assertEqual(receivedProfile.picture, "https://example.com/new-avatar.png", "a transient failure uses the saved profile")
reopened:restore(complete)
requests[6].done({status = 400, body = '{"error":"invalid_grant"}'})
t.assertEqual(receivedProfile, nil)
t.assertEqual(cookies[GoogleAccount.sessionEntry], nil, "a revoked session cannot restore again")
stop()
local previous = #requests
stop = google:signIn(complete)
stop()
t.expect(cancelled, "cancel stops the browser callback")
authorize("stale", "test_verifier", "http://127.0.0.1:1234/oauth/callback")
t.assertEqual(#requests, previous, "a late callback after cancellation is ignored")
t.assertEqual(player.video.id, "M7lc1UVf-VE")
t.expect(#(player.window.tabbedWindows or {}) <= 1, "the native tab group gains no playback window")
t.expect(web.suspendsMediaWhenHidden, "playback suspends when the tab is hidden")
t.assertEqual(navigations[1].url, "https://www.youtube.com/embed/M7lc1UVf-VE?autoplay=1")
t.assertEqual(navigations[1].headers.Referer, "https://org.luaobjc.youtube-browser")
t.expect(web.configuration.preferences.elementFullscreenEnabled, "YouTube can present its fullscreen player")
native._invokeAction(watchBack)
t.expect(not first.watching and first.actions.canGoForward(), "Back restores the source results")
t.expect(web.mediaSuspended, "returning to results suspends the retained player")
t.assertEqual(first.window.title, "new query")
t.assertEqual(toolbarItem(first, "youtubeSearch").searchField, queryField, "Back restores the search field")
native._invokeAction(toolbarItem(first, "history").subitems[2])
t.expect(first.watching, "Forward returns to the same watch page")
share = toolbarItem(first, "share")
t.assertEqual(#navigations, 1, "Back and Forward reuse playback without loading the video again")
app:play(first.page:data().rows[1])
t.assertEqual(#navigations, 1, "the current video keeps its position")
app:play({id = "aqz-KE-bpKQ", title = "Another video"})
t.assertEqual(player.window.title, "Another video", "switching videos updates the tab title")
t.assertEqual(player.window.subtitle, "", "a video without a channel clears the previous subtitle")
t.assertEqual(toolbarItem(player, "share"), share, "switching videos reuses the native share item")
t.assertEqual(share.shareURL.absoluteString, YouTube.watchURL(player.video.id), "Share updates to the new video")
t.assertEqual(first.player, player)
t.assertEqual(first.player.content.refs.web, web, "other videos reuse the same native player")
t.assertEqual(#navigations, 2)
t.assertEqual(savedHistory[1].id, "aqz-KE-bpKQ", "the most recently opened video leads local history")
t.assertEqual(player.details.view.refs.description.text, "The first line.\nMore about the clip.",
	"the About card displays the complete multiline description immediately")
t.expect(player.details.view.refs["comment-test-comment"] ~= nil, "the native watch page renders @handles")
for _, lines in ipairs({true, false}) do
	t.assertEqual(native._testScrollWheel(web, -2, 0, lines), player.refs.watchScroll,
		"scrolling over the video reaches the watch page")
end
first.page.tab:finish({first.page.tab.rows[1],
	{id = "G-YNNJIe2Vk", title = "Third result"},
	{id = "dQw4w9WgXcQ", title = "Fourth result"},
	{id = "YQHsXMglC9A", title = "Fifth result"},
})
app:updateSuggestions(player)
player.window:layout(player.window.size.width)
local suggestionGrid = player.suggestions.refs.suggestionGrid
t.expect(suggestionGrid ~= nil and player.suggestions.refs.shelf == nil,
	"suggestions form a grid on the watch page without a nested shelf")
local sourceRows = {}
local previousVideo = player.video
for index = 1, 15 do
	table.insert(sourceRows, {id = string.format("fixture%04d", index), title = "Video " .. index,
		channel = "Channel " .. index, duration = "10:00"})
end
first.page.tab:finish(sourceRows)
app:updateSuggestions(player)
player.window:layout(player.window.size.width)
suggestionGrid = player.suggestions.refs.suggestionGrid
t.assertEqual(#suggestionGrid.subviews, 4, "twelve suggestions occupy three rows below the heading")
for index = 2, 4 do
	local row = suggestionGrid.subviews[index]
	t.assertEqual(#row.subviews, 4, "each suggestion row has four videos")
	for _, card in ipairs(row.subviews) do
		t.expect(math.abs(card.frame.size.width - row.subviews[1].frame.size.width) <= 1,
			"suggestion columns have equal widths")
	end
end
local previousSize = player.window.size
for _, width in ipairs({620, 1000, 1500}) do
	player.window.size = ns.Size(width, 660)
	player.window:layout(width)
	local card = suggestionGrid.subviews[2].subviews[1]
	local channel = assert(findLabel(card, "Channel 1"))
	local duration = assert(findLabel(card, "10:00"))
	local channelFrame, durationFrame = channel.frameInWindow, duration.frameInWindow
	t.assertEqual(channelFrame.origin.y + channelFrame.size.height / 2,
		durationFrame.origin.y + durationFrame.size.height / 2,
		"the thumbnail channel and duration share a single centered line")
	t.expect(channelFrame.origin.x + channelFrame.size.width < durationFrame.origin.x,
		"the duration follows the channel without overlap")
	t.expect(durationFrame.size.width >= duration.intrinsicContentSize.width,
		"the thumbnail duration is never truncated at narrow widths")
end
player.window.size = previousSize
player.suggestions.actions["play-fixture0001"]()
t.assertEqual(player.video.id, "fixture0001", "suggestion actions replace the current video")
local watched = player.origin.page.tab:suggestions("fixture0001")
t.assertEqual(#watched, 12, "suggestions stop at twelve")
t.assertEqual(watched[1].id, "fixture0002", "the currently playing video is excluded")
app:play(previousVideo, first)

selectSidebar(first, "search")
t.expect(first.searching, "the video sidebar routes Search to the browsing tab")
local fromVideo = app:newTab(first, "sound design")
t.expect(not fromVideo.actions.canGoForward(), "unrelated results do not forward to the video")
t.assertEqual(#queued, 7, "video search goes straight to the query")
t.expect(queued[7].request.url:find("q=sound%20design", 1, true) ~= nil)
t.assertEqual(fromVideo.searchField.stringValue, "sound design", "the search page displays the submitted query")
t.assertEqual(#fromVideo.window.tabbedWindows, 2, "the search opens in the same window group")
queued[7].done({status = 200, body = '{"items":[]}'})
t.assertEqual(fromVideo.page:data().state, "empty")
t.assertEqual(first.page:data().state, "results", "the source results stay open")
t.assertEqual(first.player, player, "video search keeps the player")
app:play({id = "G-YNNJIe2Vk", title = "Independent video"}, fromVideo)
t.expect(fromVideo.watching and not first.watching, "playback navigation belongs to the clicked tab")
t.assertEqual(fromVideo.window, fromVideo.player.window)
t.assertEqual(first.player.video.id, "aqz-KE-bpKQ", "playing elsewhere preserves the first video")
first.actions.forward()
app:play(first.player.video, fromVideo)
like, dislike = table.unpack(toolbarItem(first, "rating").subitems)
-- Menu validation uses the key window. Headless AppKit leaves the windows hidden.
app.activeVideo = function() if first.watching then return first.player end end
local playedID = player.video.id
native._invokeAction(like)
t.expect(savedMarks[1].liked and not savedMarks[1].bookmarked, "Like stores a local mark")
t.assertEqual(like.label, "Remove Like")
t.assertEqual(toolbarItem(fromVideo, "rating").subitems[1].label, "Remove Like",
	"open windows watching the same video reflect its saved rating")
fromVideo.window:close()
native._invokeAction(dislike)
t.expect(savedMarks[1].disliked and not savedMarks[1].liked, "Dislike replaces Like")
t.expect(dislike.label == "Remove Dislike" and like.label == "Like", "the toolbar shows the selected rating")
t.expect(menuItem("Video", "Dislike in Video Browser").checked, "the menu reflects the toolbar rating")
native._invokeAction(dislike)
t.expect(#savedMarks == 0, "clicking an active rating clears it")
native._performMainMenuItem("Video", "Like in Video Browser")
native._performMainMenuItem("Video", "Bookmark")
t.expect(savedMarks[1].liked and savedMarks[1].bookmarked, "bookmarking preserves the local like")
t.expect(menuItem("Video", "Bookmark").checked, "the menu shows the current bookmark state")
selectSidebar(first, "bookmarks")
t.assertEqual(first.page:data().heading, "Bookmarks")
t.assertEqual(first.page:data().rows[1].id, playedID)
first.actions.forward()
local oldClipboard, copied = ns.copyToClipboard
ns.copyToClipboard = function(url) copied = url end
native._performMainMenuItem("Video", "Copy Video Link")
ns.copyToClipboard = oldClipboard
t.assertEqual(copied, YouTube.watchURL(playedID))
local reopenedLibrary = Controller.new(api, fakeAccount, fakeLibrary)
reopenedLibrary:createWindow()
local reopenedTab = reopenedLibrary.tabs[1]
reopenedTab.actions.history()
t.assertEqual(reopenedTab.page:data().heading, "History")
t.assertEqual(reopenedTab.page:data().rows[1].id, playedID, "watch history survives reopening")
reopenedTab.actions.clearHistory()
t.assertEqual(reopenedTab.page:data().rows[1].id, playedID, "Cancel keeps local history")
selectSidebar(reopenedTab, "bookmarks")
t.assertEqual(reopenedTab.page:data().rows[1].id, playedID, "bookmarks survive a fresh app instance")
native._invokeAction(reopenedTab.results.refs.youtubeAttribution)
t.expect(not reopenedTab.page:data().bookmarks, "the grid attribution opens YouTube browsing")
reopenedTab.window:close()
app:installCommands()
native._performMainMenuItem("Video", "Bookmark")
t.assertEqual(first.page:data().state, "empty", "removing a bookmark updates the open bookmarks grid")
t.expect(savedMarks[1].liked and not savedMarks[1].bookmarked, "removing a bookmark keeps the local like")
native._invokeAction(player.footer.refs.youtubeAttribution)
t.expect(not first.page:data().bookmarks, "the playback attribution returns to YouTube browsing")
t.assertEqual(first.player, player, "following attribution preserves the window’s player")
selectSidebar(first, "bookmarks")
selectSidebar(first, "home")
t.expect(first.page:data().browse, "Home opens Popular on YouTube from playback when signed out")
t.assertEqual(first.player, player, "Home keeps the watch page available")

player.window:close()
t.assertEqual(first.player, nil, "closing playback releases its controller")
t.expect(not first.actions.canGoForward(), "closing playback clears the source's forward destination")
t.assertEqual(#app.tabs, 0, "closing the window closes both browse and watch pages")
t.expect(not menuItem("Video", "Bookmark").enabled, "closing playback disables video commands")
t.expect(player.content:isDisposed(), "closing playback unmounts the WebView")
WebPage.loadURL = originalLoad

local noKey = YouTube.new(http, ns.json_parse, nil)
local unconfigured = Controller.new(noKey, fakeAccount, fakeLibrary)
unconfigured:createWindow()
local unconfiguredTab = unconfigured.tabs[1]
t.assertEqual(unconfiguredTab.page:data().state, "error", "missing credentials show an error on the home page")
t.assertEqual(#unconfiguredTab.page:data().rows, 0, "missing credentials never show sample videos")
unconfiguredTab.window:close()
noKey:search("query", function(rows, message)
	t.assertEqual(rows, nil)
	t.expect(message:find("missing its YouTube configuration", 1, true) ~= nil)
end)
t.assertEqual(#queued, 7, "missing key does not spend quota")
YouTube.new(http, ns.json_parse, "test"):popular(function(rows)
	t.assertEqual(#rows, 5, "the popular feed retains every returned video")
	t.assertEqual(rows[1].id, "M7lc1UVf-VE", "chart responses have a direct video ID")
	t.assertEqual(rows[2].id, "aqz-KE-bpKQ", "short square videos remain visible")
	t.assertEqual(rows[3].duration, "1:02:03")
	t.assertEqual(rows[4].duration, nil, "live streams can lack duration")
	t.assertEqual(rows[5].duration, "0:59", "short videos with unknown dimensions remain visible")
end)
t.expect(queued[8].request.url:find("&chart=mostPopular", 1, true) ~= nil)
queued[8].done({status = 200, body = [[{"items":[
	{"id":"M7lc1UVf-VE","snippet":{"title":"Landscape"},"contentDetails":{"duration":"PT3M"},"player":{"embedWidth":"640","embedHeight":"360"}},
	{"id":"aqz-KE-bpKQ","snippet":{"title":"Square"},"contentDetails":{"duration":"PT3M"},"player":{"embedWidth":"640","embedHeight":"640"}},
	{"id":"fJ9rUzIMcZQ","snippet":{"title":"Long portrait"},"contentDetails":{"duration":"PT1H2M3S"},"player":{"embedWidth":"360","embedHeight":"640"}},
	{"id":"hT_nvWreIhg","snippet":{"title":"Live"},"contentDetails":{"duration":"P0D"}},
	{"id":"kXYiU_JCYtU","snippet":{"title":"Unknown aspect ratio"},"contentDetails":{"duration":"PT59S"}}
]}]]})
local Tabs = require("apps.youtube.models.SearchTabs")
local resultTab = Tabs:open()
resultTab:finish({{id = "jNQXAC9IVRw", duration = "1:02:03"}, {id = "M7lc1UVf-VE", duration = "7:09"}})
local suggestions = resultTab:suggestions("M7lc1UVf-VE")
t.assertEqual(#suggestions, 1)
t.assertEqual(suggestions[1].id, "jNQXAC9IVRw", "a video's ID alone never hides it")
t.assertEqual(suggestions[1].duration, "1:02:03", "suggestions reuse the result's playback metadata")
resultTab:delete()

-- The test transport can still deliver a response after cancelling a request.
local pendingDetails, detailsCancelled
local filteredAPI = YouTube.new(function(request, done)
	if request.url:find("part=contentDetails&id=", 1, true) then
		pendingDetails = done
		return function() detailsCancelled = true end
	else
		done({status = 200, body = [[{"items":[{"id":{"videoId":"M7lc1UVf-VE"},"snippet":{"title":"First result"}}]}]]})
	end
end, ns.json_parse, "test")
local published = false
local cancelFilteredSearch = filteredAPI:search("cancel metadata", function() published = true end)
cancelFilteredSearch()
t.expect(detailsCancelled, "cancelling search also cancels the metadata request")
pendingDetails({status = 200, body = [[{"items":[{"id":"M7lc1UVf-VE","contentDetails":{"duration":"PT10M"}}]}]]})
t.expect(not published, "a cancelled search ignores late playback metadata")

local xml = require("ui.xml")
local defaultButton = ns.Button {title = "Default"}
local linkButton = ns.Button {title = "Go to video", pointerStyle = "link"}
t.assertEqual(defaultButton.pointerStyle, "default", "other buttons keep the system pointer")
t.assertEqual(linkButton.pointerStyle, "link", "buttons can opt into the pointing hand")
local activeTrackingAreas = #linkButton.trackingAreas
linkButton.pointerStyle = "link"
t.assertEqual(#linkButton.trackingAreas, activeTrackingAreas, "reapplying the pointer style reuses the tracking area")
linkButton.pointerStyle = "default"
t.assertEqual(#linkButton.trackingAreas, activeTrackingAreas - 1, "resetting the pointer style removes its tracking area")

local function metadataFrames(title)
	local card = xml.renderFile("apps/youtube/views/components/VideoCard.etlua", {
		video = {id = "test", title = title, channel = "Test Channel"},
		resources = app.resources,
		actions = {["play-test"] = function() end},
	}, ns)
	t.assertEqual(card.pointerStyle, "link", "the whole video card uses the pointing hand")
	card.size = ns.Size(220, 187)
	card:layout(220)
	return assert(findLabel(card, title)).frame, assert(findLabel(card, "Test Channel")).frame
end

local shortTitle, shortChannel = metadataFrames("Short title")
local longTitle, longChannel = metadataFrames("A longer video title that wraps onto a second line")
t.expect(longTitle.size.height > shortTitle.size.height, "the long title wraps")
t.assertEqual(shortChannel.origin.y - longChannel.origin.y, longTitle.size.height - shortTitle.size.height,
	"the channel moves down by just the added title line")

local _, image = xml.render('<AsyncImage id="thumbnail" url="https://i.ytimg.com/thumbnail.jpg" width="208" height="117" />', {}, ns)
t.assertEqual(image.thumbnail.className, "LuaAsyncImageView", "the thumbnail is a native image view")
t.assertEqual(image.thumbnail.image, nil, "offscreen images wait to fetch")
t.assertEqual(image.thumbnail.fixedWidth, 208)
t.assertEqual(image.thumbnail.fixedHeight, 117)

for _, example in ipairs({
	{width = 305, columns = 2}, {width = 175, columns = 1},
	{width = 175, minimumColumns = 3, columns = 3}, {width = 480, minimumColumns = 3, columns = 4},
}) do
	local grid = ns.LazyVGrid {
		columns = example.minimumColumns, minimumColumnWidth = 100, itemAspectRatio = 2, itemFooterHeight = 12,
		spacing = 10, itemCount = 6, itemFactory = function() return ns.Text("Card") end,
	}
	local window = ns.Window{content = grid, width = example.width, height = 70, visible = false}
	native._appkitLayout(window)
	local columns = example.columns
	local budgets = grid.contentSize.width - 1 - (columns - 1) * 10
	local rowHeight = math.ceil(math.floor(budgets / columns) / 2) + 12
	local rows = math.ceil(6 / columns)
	t.assertEqual(grid.documentView.frame.size.height, rows * rowHeight + (rows - 1) * 10,
		"adaptive columns preserve thumbnail aspect and footer space")
	window:close()
end

for _, width in ipairs({200, 620, 1200}) do
	local _, refs = xml.render([[
		<ScrollView id="page" maxWidth="infinity" maxHeight="infinity">
			<VStack maxWidth="infinity" spacing="14">
				<Label id="heading" text="Videos" />
				<LazyVGrid id="grid" minimumColumnWidth="200" columns="1" itemAspectRatio="2"
					spacing="10" scrollDisabled="true" maxWidth="infinity">
					<% for index = 1, 12 do %><Label text="Video <%= index %>" /><% end %>
				</LazyVGrid>
			</VStack>
		</ScrollView>
	]], {}, ns)
	local window = ns.Window{content = refs.page, width = width, height = 100, visible = false}
	native._appkitLayout(window)
	local grid = refs.grid
	local columns = math.max(1, math.floor((grid.frame.size.width - 1 + 10) / 210))
	local height = math.ceil(math.floor((grid.frame.size.width - 1 - (columns - 1) * 10) / columns) / 2)
	local rows = math.ceil(12 / columns)
	t.assertEqual(grid.frame.size.height, rows * height + (rows - 1) * 10,
		"an embedded grid fits every row at the proposed page width")
	t.expect(refs.page.documentView.frame.size.height > grid.frame.size.height,
		"the scrolling document includes its heading as well as the entire grid")
	t.assertEqual(native._testScrollWheel(grid, -2, 0, true), refs.page,
		"the embedded grid routes wheel events to the page")
	window:close()
end

os.exit(t.summary() and 0 or 1)
