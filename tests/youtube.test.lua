_G.__headless = true

local t = require("TestKit")
local ns = require("AppKit")
local native = require("AppKitNative")
local Controller = require("apps.youtube.Controller")
local YouTube = require("apps.youtube.services.YouTube")
local WebPage = require("ui.webpage")
local Fake = require("tests.support.youtube")
local VideoFormat = require("apps.youtube.helpers.VideoFormat")

-- What the page a window shows answers now, and where the window is.
local function shown(tab) return tab.page.request:data({}) end
local function location(tab) return tab.history[tab.position] end
local function search(tab, query) tab:show("search", {query = query}) end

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

local function toolbarItem(tab, identifier, optional)
	local function find(items)
		for _, item in ipairs(items or {}) do
			if item.itemIdentifier == identifier then return item end
			local nested = find(item.subitems)
			if nested then return nested end
		end
	end
	local item = find(tab.window.toolbar.items)
	if not item and not optional then error("Missing toolbar item " .. identifier) end
	return item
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
	local rows = {search = 0, home = 1, shorts = 2, forYou = 3, subscriptions = 4, channels = 5,
		watchLater = 7, playlists = 8, history = 9, bookmarks = 10}
	tab.navigation.list:selectRow(assert(rows[destination]), false)
end

local queued = {}
local function http(request, done)
	if request.url:find("youtube.com/feeds/videos.xml", 1, true) then
		done({status = 200, body = "<feed></feed>"})
		return
	end
	if request.url:find("part=contentDetails,player&id=", 1, true) then
		done({status = 200, body = [[
			{"items":[
				{"id":"M7lc1UVf-VE","contentDetails":{"duration":"PT10M"}},
				{"id":"jNQXAC9IVRw","contentDetails":{"duration":"PT19S"},"player":{"embedWidth":"640","embedHeight":"480"}},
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
	done({{id = "test-comment", author = "@GoogleDevelopers", channelId = "UC-test-channel", text = "@sectionSize", publishedAt = "2024-01-01", likes = 1, replyCount = 6}})
end
local replyRequests = 0
api.replies = function(_, _, _, done)
	replyRequests = replyRequests + 1
	local rows = {}
	for index = 1, 6 do
		table.insert(rows, {id = "test-reply-" .. index, author = "Viewer " .. index, channelId = index == 1 and "UC-test-channel" or nil, text = "Reply " .. index, likes = 0})
	end
	done(rows)
end
local channelFixture = {id = "UC-test-channel", title = "AB", uploads = "UU-test-channel"}
local channelRows = {{id = "M7lc1UVf-VE", title = "Currently playing", channel = "AB"}}
for index = 1, 6 do
	table.insert(channelRows, {id = "upload0000" .. index, title = "Upload " .. index, channel = "AB"})
end
api.channels = function(_, ids, done) done(ids[1] == channelFixture.id and {channelFixture} or {}) end
api.uploads = function(_, _, done) done(channelRows) end
-- One Appwrite in memory; each controller reaches it through a backend of
-- its own, as each launch of the app does.
local remote = {}
local function newBackend() return Fake.new({tables = remote}).backend end
local function rated(videoId)
	local row = Fake.rows({tables = remote}, "video-ratings", {videoId = videoId})[1]
	return row and row.rating
end

-- Appwrite login survives a new controller without using any Keychain entries.
do
	local originalGet, originalSet, originalRemove = ns.Credentials.get, ns.Credentials.set, ns.Credentials.remove
	local cookies = ns.SessionCookies
	local function unexpected() error("Video Browser must never access the Keychain") end
	ns.Credentials.get, ns.Credentials.set, ns.Credentials.remove = unexpected, unexpected, unexpected
	local records = {}
	ns.SessionCookies = {
		get = function(name) return records[name] end,
		set = function(name, value) records[name] = value; return true end,
		remove = function(name) records[name] = nil; return true end,
	}
	local inertLibrary = {load = function() return {} end, loadHistory = function() return {} end}
	local original = Controller.new(api, nil, inertLibrary)
	t.assertEqual(original.account.secrets.read(), nil, "no previous cookie starts in guest mode")
	t.expect(original.account.secrets.write("fixture-token"))
	local reopened = Controller.new(api, nil, inertLibrary)
	t.assertEqual(reopened.account.secrets.read(), "fixture-token", "reopening reads the persisted cookie")
	t.expect(reopened.account.secrets.remove())
	t.assertEqual(original.account.secrets.read(), nil, "sign-out removes the cookie")
	ns.SessionCookies = cookies
	ns.Credentials.get, ns.Credentials.set, ns.Credentials.remove = originalGet, originalSet, originalRemove
end

local savedMarks = {}
local savedHistory = {}
local fakeLibrary = {
	accepted = function() return true end,
	load = function() return savedMarks end,
	save = function(_, rows) savedMarks = rows; return true end,
	loadHistory = function() return savedHistory end,
	saveHistory = function(_, rows) savedHistory = rows; return true end,
}
local app = Controller.new(api, newBackend(), fakeLibrary)
local setMainMenu = native._setMainMenu
local appIconPath, installedMenus
native._setMainMenu = function(name, menus, helpTopics, iconPath)
	appIconPath, installedMenus = iconPath, menus
	return setMainMenu(name, menus, helpTopics, iconPath)
end
app:createWindow()
native._setMainMenu = setMainMenu
t.assertEqual(appIconPath, "apps/youtube/assets/AppIcon.icns", "Video Browser supplies its Dock icon on launch")
t.expect(ns.Image{path = appIconPath}.image ~= nil, "AppKit can load the generated icon")
local first = app.tabs[1]
t.expect(first.window:workspaceState().hasSidebarToggle, "Home shows the native sidebar toggle")
local browseBack = assert(toolbarItem(first, "back"))
t.expect(not browseBack.enabled and not menuItem("Go", "Back").enabled and not menuItem("Go", "Forward").enabled, "both history actions start disabled")
t.expect(not menuItem("Video", "Bookmark").enabled, "video commands are disabled on Home")
t.assertEqual(menuItem("File", "New Search Tab").keyEquivalent, "t")
local sidebar = first.navigation.list
t.expect(not sidebar.drawsBackground and not sidebar.contentView.drawsBackground,
	"the list lets the native translucent sidebar show through")
t.expect(native._tableCell(sidebar, 0, 2).imageView.image ~= nil, "Shorts has a native sidebar symbol")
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
t.assertEqual(accountButton(first).accessibilityLabel, "Account")
t.expect(first.page.refs.youtubeAttribution == nil, "empty results show no attribution badge")
t.assertEqual(first.player, nil, "launch has no WebView")
t.assertEqual(shown(first).state, "empty", "launch opens the browse page")
t.expect(not first.window.tabGroup.tabBarVisible, "the native tab bar is hidden in a single-tab window")
selectSidebar(first, "search")
t.assertEqual(shown(first).state, "empty", "Search shows its discovery state before a query")
t.assertEqual(#queued, 0, "opening Search alone does not spend quota")
local queryField = first.toolbarRefs.query
t.expect(first.window:workspaceState().hasSidebarToggle, "the native sidebar toggle survives Search toolbar changes")
t.assertEqual(toolbarItem(first, "youtubeSearch").searchField, queryField, "Search is hosted in a native search toolbar item")
t.expect(not native._textFieldTestCommand(queryField, "moveDown"), "native search keeps other key commands")
native._textFieldTestInput(queryField, "  café & sound  ")
t.expect(native._textFieldTestCommand(queryField, "submit"), "Return submits the Search page")
t.assertEqual(toolbarItem(first, "youtubeSearch").searchField, queryField, "submitting keeps the native Search field mounted")
t.assertEqual(shown(first).state, "loading")
t.assertEqual(first.window.titleVisibility, 1, "Search shows the field without a page title")
t.assertEqual(first.window.title, "café & sound", "the search tab keeps its title")
t.expect(first.page.refs.videos == nil, "loading has no cards")
t.expect(queued[1].request.url:find("q=caf%C3%A9%20%26%20sound", 1, true))
t.expect(not queued[1].request.url:find("test", 1, true), "key stays out of the URL")
t.assertEqual(queued[1].request.headers["X-Goog-Api-Key"], "test")

search(first, "café & sound")
t.assertEqual(#queued, 1, "duplicate pending submissions share the request")
search(first, "new query")
t.expect(queued[1].cancelled, "new search cancels the old request")
queued[1].done({status = 200, body = '{"items":[]}'})
t.assertEqual(shown(first).state, "loading", "stale reply ignored")
queued[2].done({status = 200, body = [[
	{"items":[
		{"id":{"videoId":"M7lc1UVf-VE"},"snippet":{"title":"Cats &amp; dogs &#x1F431;","channelTitle":"AB","channelId":"UC-test-channel","thumbnails":{"medium":{"url":"https://i.ytimg.com/vi/M7lc1UVf-VE/mqdefault.jpg"}}}},
		{"id":{"videoId":"M7lc1UVf-VE"},"snippet":{"title":"Duplicate"}},
		{"id":{"videoId":"jNQXAC9IVRw"},"snippet":{"title":"Me at the zoo"}},
		{"id":{"videoId":"aqz-KE-bpKQ"},"snippet":{"title":"Short portrait video"}},
		{"id":{"videoId":"invalid/URL"},"snippet":{"title":"Bad ID"}}
	]}
]]})
t.assertEqual(shown(first).state, "results")
t.assertEqual(#shown(first).rows, 3, "YouTube results keep short and portrait videos")
t.assertEqual(shown(first).rows[2].id, "jNQXAC9IVRw", "Me at the zoo is not hidden")
t.assertEqual(shown(first).rows[2].duration, "0:19", "short videos retain duration metadata")
t.assertEqual(shown(first).rows[1].title, "Cats & dogs 🐱")
t.assertEqual(shown(first).rows[1].thumbnail, "https://i.ytimg.com/vi/M7lc1UVf-VE/mqdefault.jpg")
t.assertEqual(shown(first).rows[1].channelId, "UC-test-channel")
local count, created = native._lazyCollectionStats(first.page.refs.videos)
t.assertEqual(count, 3, "all returned videos are in the native collection")
t.expect(not first.page.refs.videos.drawsBackground, "the grid inherits the window background")
t.assertEqual(first.page.refs.youtubeAttribution.accessibilityLabel, "Developed with YouTube, browse videos",
	"the visible grid has a clickable attribution badge")
t.assertEqual(created, 0, "offscreen cards are lazy")
first.window:layout(first.window.size.width)
t.assertSize(first.page.refs.youtubeAttribution, 125, 25, "the results badge preserves its artwork aspect ratio")
local function isInside(view, container)
	while view do
		if view == container then return true end
		view = view.superview
	end
	return false
end
local resultsFooter = first.page.refs.sourceFooter
t.expect(isInside(resultsFooter, first.page.refs.pageScroll.documentView), "browse attribution scrolls with the page")
t.expect(first.page.refs.youtubeTerms ~= nil and first.page.refs.googlePrivacy ~= nil,
	"the attributed footer has both service policy links")
t.expect(findLabel(resultsFooter, "© 2026 Igor Chernakov") ~= nil, "copyright applies to the app only")
t.assertEqual(rightEdge(first.page.refs.pageScroll), rightEdge(first.window.contentView),
	"the page scroll view reaches the window's trailing edge")
t.expect(first.page.refs.videos.scrollDisabled, "the grid leaves scrolling to the whole page")
t.assertEqual(native._testScrollWheel(first.page.refs.videos, -2, 0, true), first.page.refs.pageScroll,
	"scrolling the grid scrolls the heading on the same page")
t.assertEqual(tonumber(app.resources.gridMinimumColumnWidth), 300,
	"desktop browse uses a larger thumbnail width")
t.assertEqual(first.player, nil, "search results use no WebView")

native._performMainMenuItem("File", "New Search Tab")
local second = assert(app.tabs[2], "New Search Tab opens a search tab")
t.assertEqual(second.destination, "search", "New Search Tab starts on Search")
t.assertEqual(shown(second).state, "empty")
search(second, "nothing")
queued[3].done({status = 200, body = '{"items":[]}'})
t.assertEqual(shown(second).state, "empty")
t.assertEqual(shown(first).state, "results", "second tab preserves the first tab")
search(second, "quota")
queued[4].done({status = 403, body = '{"error":{"errors":[{"reason":"quotaExceeded"}]}}'})
t.assertEqual(shown(second).state, "error")
t.expect(shown(second).message:find("quota", 1, true) ~= nil)
search(second, "offline")
queued[5].done(nil, "private transport details")
t.expect(shown(second).message:find("connection", 1, true) ~= nil)
search(second, "pending")
second.window:close()
t.expect(queued[6].cancelled, "closing a tab cancels its request")
queued[6].done(nil)
t.assertEqual(#app.tabs, 1)

local originalLoad = WebPage.loadURL
local navigations = {}
WebPage.loadURL = function(_, url, headers)
	table.insert(navigations, {url = url, headers = headers})
end
local resultButton = ns.Button({action = first.page.actions["play-M7lc1UVf-VE"]})
native._invokeAction(resultButton, true)
local background = assert(app.tabs[2], "Command-click opens a video in a new tab")
t.assertEqual(background.player.video.id, "M7lc1UVf-VE", "the new tab plays the selected video")
t.expect(not first.watching and first.player == nil, "Command-click leaves the source search untouched")
t.assertEqual(background.played["M7lc1UVf-VE"].queue, first.page.request.rows, "the new tab retains the result queue")
background.window:close()
navigations = {}
first.page.actions["play-M7lc1UVf-VE"]()
local player = assert(first.player)
t.assertEqual(player.window, first.window, "clicking a result plays it in the current window")
t.expect(not toolbarItem(first, "youtubeSearch", true), "the search field stays on the Search page, not on the video")
t.assertEqual(#app.tabs, 1, "watching keeps one document open")
t.expect(not first.window.tabGroup.tabBarVisible, "watching keeps the single document tab bar hidden")
t.expect(isInside(player.refs.sourceFooter, player.refs.watchScroll.documentView), "the watch footer scrolls with the video page")
local watchBack = assert(toolbarItem(player, "back"))
t.expect(watchBack.enabled and menuItem("Go", "Back").enabled and not menuItem("Go", "Forward").enabled, "only Back is enabled at the end of history")
local controls = player.bar.refs
local share = controls.share
t.assertEqual(player.window.toolbar.items[1].subitems[2], watchBack)
t.expect(not toolbarItem(player, "forward", true), "Forward is a Go menu command, not a toolbar button")
t.assertEqual(menuItem("Go", "Back").keyEquivalent, "[")
t.assertEqual(menuItem("Go", "Forward").keyEquivalent, "]")
t.assertEqual(player.window.toolbar.items[2].itemIdentifier, "lua-objc.sidebarTrackingSeparator")
t.assertEqual(share.shareURL, YouTube.watchURL(player.video.id), "Share carries the playing video's URL")
t.expect(controls.like.enabled and controls.dislike.enabled, "video ratings are available when watching")
t.expect(player.window.titleVisibility == 1 and player.window.titlebarAppearsTransparent,
	"playback has no visible window title")
t.assertEqual(player.window.title, "Cats & dogs 🐱", "the native tab keeps its title")
t.assertEqual(controls.videoTitle.text, player.window.title)
t.assertEqual(controls.videoChannel.accessibilityLabel, "AB")
t.expect(findLabel(controls.videoChannel, "AB") ~= nil, "the channel button shows the channel name")
local web = assert(player.content.refs.web)
t.expect(web.opensLinksExternally and web.UIDelegate == web, "the embed hands off links and new-window requests")
t.expect(not web.configuration.preferences.javaScriptCanOpenWindowsAutomatically, "the embed requires a gesture for popups")
t.expect(not ns.WebView({}).opensLinksExternally, "other web views keep their normal link behavior")
t.assertEqual(player.refs.youtubeAttribution.accessibilityLabel, "Developed with YouTube, browse videos",
	"the watch footer has a clickable attribution badge")
t.expect(player.refs.footer.hidden, "nothing is reserved under playback except when there is an error")
t.expect(player.suggestions.refs.youtubeAttribution == nil, "the recommendations heading has no second badge")
t.assertEqual(controls.watchSave.superview, controls.watchSubscribe.superview, "playlist and channel controls stay grouped")
t.assertEqual(controls.watchSave.className, "NSPopUpButton", "Add to Playlist is a native menu")
t.assertEqual(controls.watchSave.menu.itemArray[2].title, "Watch Later")
t.assertEqual(controls.watchChannel.accessibilityLabel, "Open Channel")
t.assertEqual(controls.watchSubscribe.accessibilityLabel, "Subscribe")
t.expect(player.footer.refs.watchLink == nil, "the embedded player provides its own YouTube link")
t.assertEqual(accountButton(first).accessibilityLabel, "Account")
native._invokeAction(accountButton(first))
t.expect(first.destination == "account" and first.page.refs.accountPage and not app.settings,
	"the sidebar opens the dedicated account page")
t.expect(not toolbarItem(first, "youtubeSearch", true), "Account has no search field")
first.actions.back()
local function checkPlayerFit(refs, ratio)
	local scroll, video = refs.watchScroll, refs.playerViewport.frameInWindow
	-- WebKit draws whole points, so the page rounds up and the player clips it.
	local page = refs.web.frame.size
	t.expect(page.width >= video.size.width and page.width - video.size.width < 1
		and page.height >= video.size.height and page.height - video.size.height < 1,
		"the page covers the whole player")
	local pane = scroll.frameInWindow
	local height = math.min(scroll.contentSize.height, scroll.contentSize.width / ratio)
	t.expect(math.abs(video.size.height - height) < 0.01 and math.abs(video.size.width - height * ratio) < 0.01,
		"the player uses the largest frame that fits both axes")
	t.expect(math.abs(video.origin.x + video.size.width / 2 - pane.origin.x - scroll.contentSize.width / 2) < 0.01,
		"the player stays centered when height limits its width")
	t.expect(video.origin.y >= pane.origin.y - 0.5, "the bottom controls are visible without scrolling")
end
for _, size in ipairs({ns.Size(620, 330), ns.Size(1000, 660), ns.Size(1200, 420), ns.Size(850, 850)}) do
	player.window.size = size
	player.window:layout(size.width)
	t.assertSize(player.refs.youtubeAttribution, 125, 25, "the playback badge stays readable while resizing")
	local view = player.refs.playerViewport.frame.size
	t.expect(view.width > 0 and math.abs(view.width * 9 - view.height * 16) < 0.01,
		("the player fits 16:9 at %dx%d"):format(size.width, size.height))
	checkPlayerFit(player.refs, 16 / 9)
	t.expect(view.height >= 200, "the embedded player keeps its minimum viewport")
	local pane, videoFrame = player.refs.watchScroll.frameInWindow, player.refs.playerViewport.frameInWindow
	t.assertEqual(pane.size.height, player.window.contentView.frame.size.height)
	local document = player.refs.watchScroll.documentView.frameInWindow
	local videoTop = videoFrame.origin.y + videoFrame.size.height
	t.expect(math.abs(document.origin.y + document.size.height - videoTop) < 0.01,
		"the player has no padding above it")
	-- NSClipView rounds the scroll position to a backing pixel, while 16:9 heights can be fractional.
	local gap = pane.origin.y + pane.size.height - videoTop
	t.expect(math.abs(gap) * player.window.backingScaleFactor <= 0.5 + 0.001,
		"the full-width video starts at the top edge of the window")
	local bar = player.refs.watchBar.frameInWindow
	t.expect(bar.origin.y + bar.size.height < videoFrame.origin.y, "video information sits below the player")
	local refs = player.bar.refs
	t.expect(rightEdge(refs.videoTitle) < refs.watchChannel.frameInWindow.origin.x, "title clears the controls")
	t.assertEqual(rightEdge(refs.share), rightEdge(player.refs.watchBar) - tonumber(app.resources.pagePadding),
		"Share sits at the trailing margin")
	for _, id in ipairs({"watchChannel", "watchSubscribe", "watchSave", "like", "dislike", "share"}) do
		local item = refs[id].frameInWindow
		t.expect(math.abs(item.origin.y + item.size.height / 2 - bar.origin.y - bar.size.height / 2) < 0.01,
			id .. " is centered on the information row")
	end
end

t.assertEqual(player.video.id, "M7lc1UVf-VE")
t.assertEqual(first.navigation.list.documentView.selectedRow, -1, "a playing video selects no sidebar row, not a section header")
t.expect(#(player.window.tabbedWindows or {}) <= 1, "the native tab group gains no playback window")
t.expect(web.suspendsMediaWhenHidden, "playback suspends when the tab is hidden")
t.assertEqual(navigations[1].url, "https://www.youtube.com/embed/M7lc1UVf-VE?autoplay=1")
t.assertEqual(navigations[1].headers.Referer, "https://org.luaobjc.youtube-browser")
t.expect(web.configuration.preferences.elementFullscreenEnabled, "YouTube can present its fullscreen player")
native._invokeAction(watchBack)
t.expect(not first.watching and first.actions.canGoForward(), "Back restores the source results")
t.expect(web.mediaSuspended, "returning to results suspends the retained player")
t.assertEqual(first.window.title, "new query")
t.expect(first.window.titleVisibility == 1 and first.window.titlebarAppearsTransparent,
	"Back from playback keeps the title bar hidden")
t.assertEqual(toolbarItem(first, "youtubeSearch").searchField.stringValue, "new query", "Back to Search shows its field and query")
t.expect(first.page.refs.pageScroll.automaticallyAdjustsContentInsets,
	"the restored results still clear Search after leaving playback")
t.expect(menuItem("Go", "Forward").enabled, "Forward enables after going back")
local function goMenu(title)
	for _, menu in ipairs(installedMenus) do
		for _, item in ipairs(menu.title == "Go" and menu.items or {}) do
			if item.title == title then return item.action() end
		end
	end
	error("Missing Go command " .. title)
end
goMenu("Forward")
t.expect(first.watching, "Go > Forward returns to the video")
goMenu("Back")
t.expect(not first.watching and first.destination == "search", "Go > Back returns to the results")
goMenu("Forward")
t.expect(first.watching, "Forward returns to the same watch page")
share = player.bar.refs.share
t.assertEqual(#navigations, 1, "Back and Forward reuse playback without loading the video again")
app:play(shown(first).rows[1])
t.assertEqual(#navigations, 1, "the current video keeps its position")
player.page:_didFailLoad("The video could not be loaded.")
t.expect(not player.refs.footer.hidden, "a video that did not load says why under the player")
app:play(shown(first).rows[2])
t.expect(player.refs.footer.hidden, "the next video starts without the last one's failure")
t.assertEqual(player.window.title, "Me at the zoo", "switching videos updates the tab title")
t.expect(not player.bar.refs.videoChannel and not player.bar.refs.watchChannel, "a missing channel clears its name and controls")
t.assertEqual(player.bar.refs.share, share, "switching videos reuses the native share item")
t.assertEqual(share.shareURL, YouTube.watchURL(player.video.id), "Share updates to the new video")
t.assertEqual(first.player, player)
t.assertEqual(first.player.content.refs.web, web, "other videos reuse the same native player")
t.assertEqual(#navigations, 2)
t.assertEqual(savedHistory[1].id, "jNQXAC9IVRw", "the most recently opened video leads local history")
t.assertEqual(player.details.view.refs.description.text, "The first line.\nMore about the clip.",
	"the About card displays the complete multiline description immediately")
t.expect(player.details.view.refs["comment-test-comment"] ~= nil, "the native watch page renders @handles")
local watch = player.details.view
local replyToggle = assert(watch.refs["replyToggle-test-comment"])
t.expect(findLabel(replyToggle, "6 replies") ~= nil, "the native button shows the actual reply count")
t.expect(watch.refs["replyThread-test-comment"] == nil and replyRequests == 0, "collapsed threads don't fetch replies")
native._invokeAction(replyToggle)
t.assertEqual(replyRequests, 1)
player.window:layout(player.window.size.width)
local thread = assert(watch.refs["replyThread-test-comment"])
local rule = assert(watch.refs["replyLine-test-comment"])
local author = assert(findLabel(thread, "Viewer 6"))
t.expect(rule.frame.size.width == 1 and math.abs(thread.frame.size.height - rule.frame.size.height) <= 1,
	"the native vertical rule runs along the entire reply thread")
t.expect(rule.frameInWindow.origin.x < author.frameInWindow.origin.x, "reply text sits to the right of the rule")
t.expect(watch.refs["replyToggle-test-comment"].accessibilityLabel == "Hide 6 replies")
native._invokeAction(watch.refs["replyToggle-test-comment"])
t.expect(watch.refs["replyThread-test-comment"] == nil, "the thread collapses on a second click")
native._invokeAction(watch.refs["replyToggle-test-comment"])
t.assertEqual(replyRequests, 1, "reopening the thread reuses loaded replies")
native._invokeAction(watch.refs["replyToggle-test-comment"])

for _, lines in ipairs({true, false}) do
	t.assertEqual(native._testScrollWheel(web, -2, 0, lines), player.refs.watchScroll,
		"scrolling over the video reaches the watch page")
end
first:play(player.video, {shown(first).rows[1],
	{id = "G-YNNJIe2Vk", title = "Third result"},
	{id = "dQw4w9WgXcQ", title = "Fourth result"},
	{id = "YQHsXMglC9A", title = "Fifth result"},
})
player.window:layout(player.window.size.width)
local sourceRows = {}
local previousVideo = player.video
for index = 1, 15 do
	table.insert(sourceRows, {id = string.format("fixture%04d", index), title = "Video " .. index,
		channel = "Channel " .. index, duration = "10:00"})
end
first:play(player.video, sourceRows)
player.window:layout(player.window.size.width)
local suggestedShelf = assert(player.suggestions.refs.shelf1)
local shelfCards = suggestedShelf.documentView.subviews
t.assertEqual(#shelfCards, 12, "twelve suggestions occupy one native horizontal shelf")
t.assertEqual(shelfCards[1].frame.size.width, tonumber(app.resources.shelfCardWidth), "the shelf uses Home's card width")
t.assertEqual(suggestedShelf.frameInWindow.size.width, player.refs.watchScroll.frameInWindow.size.width,
	"the shelf reaches both edges of the page")
t.expect(suggestedShelf.documentView.frame.size.width > suggestedShelf.contentView.bounds.size.width,
	"the suggestion shelf scrolls horizontally")
t.assertEqual(native._testScrollWheel(suggestedShelf.documentView, -15, -1), player.refs.watchScroll,
	"vertical trackpad motion over Suggested scrolls the watch page")
t.assertEqual(native._testScrollWheel(suggestedShelf.documentView, -1, -15), suggestedShelf,
	"horizontal trackpad motion stays in Suggested")
local previousSize = player.window.size
for _, width in ipairs({620, 1000, 1500}) do
	player.window.size = ns.Size(width, 660)
	player.window:layout(width)
	checkPlayerFit(player.refs, 4 / 3)
	t.assertEqual(player.refs.playerRow.frame.size.height, player.refs.playerViewport.frame.size.height,
		"the page reserves the taller player's full height")
	local watchDetails = player.details.view.refs
	local meta = watchDetails["commentMeta-test-comment"]
	local likes = watchDetails["commentLikes-test-comment"]
	local age = watchDetails["commentAge-test-comment"]
	t.expect(age.text:match(" ago$") ~= nil and meta == likes.superview and meta == age.superview,
		"relative dates and likes share the native author row")
	t.expect(math.abs(rightEdge(likes) - rightEdge(meta)) <= 1, "the like count sits at the trailing edge")
	t.expect(likes.frame.size.width >= likes.intrinsicContentSize.width, "likes fit without clipping")
	local about, comments = watchDetails.watchAbout, watchDetails.watchComments
	local left, right = about.frameInWindow, comments.frameInWindow
	t.expect(left.origin.x + left.size.width < right.origin.x and math.abs(left.size.width - right.size.width) <= 1,
		"About and Comments retain two equally sized columns as the window resizes")
	t.expect(math.abs(left.origin.y + left.size.height - right.origin.y - right.size.height) <= 1,
		"the columns share a top edge")
	t.expect(watchDetails.description.frame.size.width <= left.size.width
		and watchDetails["comment-test-comment"].frame.size.width <= right.size.width,
		"the description and comments stay within their respective columns")
	local card = shelfCards[1]
	local title = assert(findLabel(card, "Video 1"))
	local duration = assert(findLabel(card, "10:00"))
	t.expect(title.frameInWindow.origin.y < duration.frameInWindow.origin.y,
		"the suggestion title is below the picture, with a duration badge overlaid")
end
player.window.size = previousSize
player.suggestions.actions["play-fixture0001"]()
t.assertEqual(player.video.id, "fixture0001", "suggestion actions replace the current video")
player.window:layout(previousSize.width)
t.assertEqual(player.refs.web, web, "changing aspect ratio keeps the same web view")
local restored = player.refs.playerViewport.frame.size
t.expect(math.abs(restored.width * 9 - restored.height * 16) < 0.01,
	"an unknown video format restores the widescreen player")
local watched = first:suggestions("fixture0001")
t.assertEqual(#watched, 12, "suggestions stop at twelve")
t.assertEqual(watched[1].id, "fixture0002", "the currently playing video is excluded")
app:play(previousVideo, first)

first.actions.searchPage()
t.expect(not first.watching and first.destination == "search", "Search leaves the video for the Search page")
t.assertEqual(toolbarItem(first, "youtubeSearch").searchField, first.toolbarRefs.query, "the Search page brings its field")
local fromVideo = app:newTab(first, "sound design")
t.expect(not fromVideo.actions.canGoForward(), "unrelated results do not forward to the video")
t.assertEqual(#queued, 7, "video search goes straight to the query")
t.expect(queued[7].request.url:find("q=sound%20design", 1, true) ~= nil)
t.assertEqual(fromVideo.toolbarRefs.query.stringValue, "sound design", "Search displays the submitted query")
t.assertEqual(#fromVideo.window.tabbedWindows, 2, "the search opens in the same window group")
queued[7].done({status = 200, body = '{"items":[]}'})
t.assertEqual(shown(fromVideo).state, "empty")
t.assertEqual(shown(first).state, "results", "the source results stay open")
t.assertEqual(first.player, player, "video search keeps the player")
app:play({id = "G-YNNJIe2Vk", title = "Independent video"}, fromVideo)
t.expect(fromVideo.watching and not first.watching, "playback navigation belongs to the clicked tab")
t.assertEqual(fromVideo.window, fromVideo.player.window)
t.assertEqual(first.player.video.id, "jNQXAC9IVRw", "playing elsewhere preserves the first video")
first.actions.back()
app:play(first.player.video, fromVideo)
-- Menu validation uses the key window. Headless AppKit leaves the windows hidden.
app.activeVideo = function() if first.watching then return first.player end end
local playedID = player.video.id
native._invokeAction(player.bar.refs.like)
t.assertEqual(rated(playedID), "like", "Like saves an app rating")
t.assertEqual(player.bar.refs.like.accessibilityLabel, "Remove Like")
t.assertEqual(fromVideo.player.bar.refs.like.accessibilityLabel, "Remove Like",
	"open windows watching the same video reflect its saved rating")
fromVideo.window:close()
native._invokeAction(player.bar.refs.dislike)
t.assertEqual(rated(playedID), "dislike", "Dislike replaces Like")
t.expect(player.bar.refs.dislike.accessibilityLabel == "Remove Dislike" and player.bar.refs.like.accessibilityLabel == "Like",
	"the watch controls show the selected rating")
t.expect(menuItem("Video", "Dislike in Video Browser").checked, "the menu reflects the selected rating")
native._invokeAction(player.bar.refs.dislike)
t.expect(not rated(playedID), "clicking an active rating clears it")
native._performMainMenuItem("Video", "Like in Video Browser")
native._performMainMenuItem("Video", "Bookmark")
t.expect(rated(playedID) == "like" and savedMarks[1].bookmarked, "bookmarking preserves the rating")
t.expect(menuItem("Video", "Bookmark").checked, "the menu shows the current bookmark state")
selectSidebar(first, "bookmarks")
t.assertEqual(first.window.title, "Bookmarks")
t.assertEqual(shown(first).rows[1].id, playedID)
t.expect(first.actions.canGoBack() and not first.actions.canGoForward(), "sidebar navigation appends a stack entry")
first.actions.back()
local oldClipboard, copied = ns.copyToClipboard
ns.copyToClipboard = function(url) copied = url end
native._performMainMenuItem("Video", "Copy Video Link")
ns.copyToClipboard = oldClipboard
t.assertEqual(copied, YouTube.watchURL(playedID))
local reopenedLibrary = Controller.new(api, newBackend(), fakeLibrary)
reopenedLibrary:createWindow()
local reopenedTab = reopenedLibrary.tabs[1]
reopenedTab.actions.history()
t.assertEqual(reopenedTab.window.title, "History")
t.assertEqual(shown(reopenedTab).rows[1].id, playedID, "watch history survives reopening")
t.assertEqual(shown(reopenedTab).rows[1].playerRatio, 4 / 3, "history keeps the player ratio")
reopenedTab.actions.clearHistory()
t.assertEqual(shown(reopenedTab).rows[1].id, playedID, "Cancel keeps local history")
selectSidebar(reopenedTab, "bookmarks")
t.assertEqual(shown(reopenedTab).rows[1].id, playedID, "bookmarks survive a fresh app instance")
t.assertEqual(shown(reopenedTab).rows[1].playerRatio, 4 / 3, "bookmarks keep the player ratio")
native._invokeAction(reopenedTab.page.refs.youtubeAttribution)
t.assertEqual(reopenedTab.destination, "home", "the grid attribution opens YouTube browsing")
reopenedTab.window:close()
app:installCommands()
native._performMainMenuItem("Video", "Bookmark")
t.assertEqual(shown(first).state, "empty", "removing a bookmark updates the open bookmarks grid")
t.expect(rated(playedID) == "like" and #savedMarks == 0, "removing a bookmark keeps the rating")
native._invokeAction(player.refs.youtubeAttribution)
t.expect(first.destination == "home" and not first.watching, "the playback attribution returns to YouTube browsing")
t.assertEqual(first.player, player, "following attribution preserves the window’s player")
selectSidebar(first, "bookmarks")
selectSidebar(first, "home")
t.expect(first.destination == "home" and not first.watching, "Home opens Popular on YouTube from playback when signed out")
t.assertEqual(first.player, player, "Home keeps the watch page available")

player.window:close()
t.assertEqual(first.player, nil, "closing playback releases its controller")
t.expect(not first.actions.canGoForward(), "closing playback clears the source's forward destination")
t.assertEqual(#app.tabs, 0, "closing the window closes both browse and watch pages")
t.expect(not menuItem("Video", "Bookmark").enabled, "closing playback disables video commands")
t.expect(player.content:isDisposed(), "closing playback unmounts the WebView")
-- Later cases exercise navigation and layout with fixture videos; they do not
-- need live YouTube loads and must remain independent of network latency.
WebPage.loadURL = function() end

local noKey = YouTube.new(http, ns.json_parse, nil)
local unconfigured = Controller.new(noKey, newBackend(), fakeLibrary)
unconfigured:createWindow()
local unconfiguredTab = unconfigured.tabs[1]
t.assertEqual(shown(unconfiguredTab).state, "error", "missing credentials show an error on the home page")
t.assertEqual(#shown(unconfiguredTab).rows, 0, "missing credentials never show sample videos")
unconfiguredTab.window:close()
noKey:search("query", function(rows, message)
	t.assertEqual(rows, nil)
	t.expect(message:find("missing its YouTube configuration", 1, true) ~= nil)
end)
t.assertEqual(#queued, 7, "missing key does not spend quota")
YouTube.new(http, ns.json_parse, "test"):popular(function(rows)
	t.assertEqual(#rows, 5, "only videos from the requested categories appear")
	t.assertEqual(rows[1].category, "News")
	t.assertEqual(rows[5].category, "Music", "shelf order is independent of request completion order")
	t.assertEqual(rows[1].id, "M7lc1UVf-VE", "chart responses have a direct video ID")
	t.assertEqual(rows[2].id, "aqz-KE-bpKQ", "short square videos remain visible")
	t.assertEqual(rows[3].duration, "1:02:03")
	t.assertEqual(rows[4].duration, nil, "live streams can lack duration")
	t.assertEqual(rows[5].duration, "0:59", "short videos with unknown dimensions remain visible")
end)
t.expect(queued[8].request.url:find("&chart=mostPopular", 1, true) ~= nil)
t.expect(queued[8].request.url:find("videoCategoryId=25", 1, true))
t.expect(queued[9].request.url:find("videoCategoryId=10", 1, true))
t.expect(queued[10].request.url:find("videoCategoryId=20", 1, true))
queued[10].done({status = 404, body = '{"error":{"errors":[{"reason":"videoChartNotFound"}]}}'})
queued[9].done({status = 200, body = '{"items":[{"id":"kXYiU_JCYtU","snippet":{"categoryId":"10","title":"Music"},"contentDetails":{"duration":"PT59S"}}]}'})
queued[8].done({status = 200, body = [[{"items":[
	{"id":"M7lc1UVf-VE","snippet":{"categoryId":"25","title":"Landscape"},"contentDetails":{"duration":"PT3M"},"player":{"embedWidth":"640","embedHeight":"360"}},
	{"id":"aqz-KE-bpKQ","snippet":{"categoryId":"25","title":"Square"},"contentDetails":{"duration":"PT3M"},"player":{"embedWidth":"640","embedHeight":"640"}},
	{"id":"fJ9rUzIMcZQ","snippet":{"categoryId":"25","title":"Long portrait"},"contentDetails":{"duration":"PT1H2M3S"},"player":{"embedWidth":"360","embedHeight":"640"}},
	{"id":"hT_nvWreIhg","snippet":{"categoryId":"25","title":"Live"},"contentDetails":{"duration":"P0D"}},
	{"id":"kXYiU_JCYtU","snippet":{"categoryId":"24","title":"Off-category result"},"contentDetails":{"duration":"PT59S"}}
]}]]})
local suggestions = VideoFormat.suggestions({{id = "jNQXAC9IVRw", duration = "1:02:03"}, {id = "M7lc1UVf-VE", duration = "7:09"}}, "M7lc1UVf-VE")
t.assertEqual(#suggestions, 1)
t.assertEqual(suggestions[1].id, "jNQXAC9IVRw", "a video's ID alone never hides it")
t.assertEqual(suggestions[1].duration, "1:02:03", "suggestions reuse the result's playback metadata")

-- The test transport can still deliver a response after cancelling a request.
local pendingDetails, detailsCancelled
local filteredAPI = YouTube.new(function(request, done)
	if request.url:find("part=contentDetails,player&id=", 1, true) then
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

-- Exercise real macOS category links, native toolbar state, and the library layouts.
do
	local chartAPI = YouTube.new(function(request, done)
		t.expect(request.url:find("chart=mostPopular&videoCategoryId=20", 1, true) ~= nil,
			"Gaming uses the category chart, not a text search")
		local items = {}
		for n = 1, 15 do
			items[n] = ('{"id":"%011d","snippet":{"categoryId":"20","title":"Video %d"}}'):format(n, n)
		end
		done({status = 200, body = '{"items":[' .. table.concat(items, ",") .. ']}'})
	end, ns.json_parse, "fixture")
	chartAPI:popularCategory(assert(require("apps.youtube.helpers.Categories").find("gaming")), function(rows)
		t.assertEqual(#rows, 15, "category pages do not inherit Home's ten-card limit")
	end)
end
local homeLoads, categoryLoads = 0, 0
local gaming = {id = "aqz-KE-bpKQ", title = "A gaming video", channel = "Player", category = "Gaming"}
api.popular = function(_, done)
	homeLoads = homeLoads + 1
	local rows = {gaming}
	for _, category in ipairs({"News", "Music", "Gaming"}) do
		for i = 1, 6 do
			table.insert(rows, {id = category:lower() .. "-fixture-" .. i, title = category .. " " .. i,
				channel = "Fixture", category = category})
		end
	end
	done(rows)
end
api.popularCategory = function(_, category, done)
	categoryLoads = categoryLoads + 1
	t.assertEqual(category.id, "20", "the route resolves to the YouTube Gaming chart")
	done({gaming})
end
local browser = app:newTab()
native._appkitLayout(browser.window)
local homePage, homeShelf = browser.page.refs.pageScroll, browser.page.refs.shelf1
local news = browser.page.refs["category-news"].frameInWindow
t.assertEqual(browser.window.size.height - news.origin.y - news.size.height, tonumber(app.resources.pagePadding),
	"the first Home heading has only the page margin above it")
t.expect(homeShelf.documentView.frame.size.width > homeShelf.contentView.bounds.size.width,
	"Home fixture contains a horizontally scrollable shelf")
t.expect(homePage.documentView.frame.size.height > homePage.contentView.bounds.size.height,
	"Home fixture also overflows vertically")
t.assertEqual(native._testScrollWheel(homeShelf.documentView, -15, -1), homePage,
	"vertical trackpad motion over a real Home shelf reaches the page")
t.assertEqual(native._testScrollWheel(homeShelf.documentView, -1, -15), homeShelf,
	"horizontal trackpad motion over a real Home shelf reaches the shelf")
local gamingHeading = assert(browser.page.refs["category-gaming"])
t.assertEqual(gamingHeading.accessibilityLabel, "See all Gaming videos")
t.assertEqual(assert(findLabel(gamingHeading, "Gaming")).font.pointSize, 18)
ns._invokeAction(gamingHeading)
t.assertEqual(location(browser), "/category/gaming")
t.assertEqual(browser.window.title, "Gaming")
t.assertEqual(browser.window.titleVisibility, 1)
t.assertEqual(browser.navigation.selected, "home")
t.expect(browser.page.refs.videos ~= nil, "category uses the full content grid")
browser:show("category", {slug = "unknown"})
t.assertEqual(shown(browser).state, "error", "a chart YouTube does not have is refused, not requested")
browser.actions.back()
t.expect(browser.actions.canGoBack(), "category enables native Back")
browser.actions.back()
t.assertEqual(location(browser), "/home")
t.assertEqual(browser.window.titleVisibility, 1)
t.assertEqual(browser.window.title, "Home")
t.expect(browser.page.refs["category-gaming"] ~= nil, "Back restores the Home shelves")
t.assertEqual(homeLoads, 1, "Back does not reload charts")
t.assertEqual(categoryLoads, 1)

-- Clicking Home from playback is a new history entry, not a Back action.
do
	local loadURL = WebPage.loadURL
	local plays = 0
	WebPage.loadURL = function() plays = plays + 1 end
	app:play(gaming, browser)
	selectSidebar(browser, "home")
	t.expect(not browser.watching and browser.actions.canGoBack() and not browser.actions.canGoForward(),
		"Home from a video enables Back only")
	local back = assert(toolbarItem(browser, "back"))
	t.expect(back.enabled and not browser.actions.canGoForward(), "navigating Home clears Forward")
	native._invokeAction(back)
	t.expect(browser.watching and browser.player.video.id == gaming.id, "Back restores the watched video")
	t.assertEqual(plays, 1, "Back reuses the same player without restarting it")
	t.expect(browser.actions.canGoForward(), "the new Home entry is now ahead")
	browser.actions.forward()
	t.expect(not browser.watching and browser.destination == "home", "Forward returns to the newer Home")
	browser.actions.back()
	selectSidebar(browser, "search")
	t.expect(browser.destination == "search" and not browser.actions.canGoForward(), "new sidebar navigation clears the old forward branch")
	WebPage.loadURL = loadURL
end

-- All empty library routes use the same pane as Subscriptions, not inline labels.
do
	local function emptyPane()
		native._appkitLayout(browser.window)
		local refs = browser.page.refs
		t.expect(refs.pageStatus ~= nil and refs.libraryRows == nil and browser.sheets.sheet == nil,
			"an empty library uses the page status rather than empty management rows")
		local frame, pane = refs.pageStatus.frameInWindow, refs.pageStatusPane.frameInWindow
		local x, y = frame.origin.x + frame.size.width / 2, frame.origin.y + frame.size.height / 2
		t.expect(math.abs(x - pane.origin.x - pane.size.width / 2) <= 1, "empty state is horizontally centered")
		t.expect(math.abs(y - pane.origin.y - pane.size.height / 2) <= 1, "empty state is vertically centered")
		return x, y
	end
	for _, width in ipairs({620, 1000, 1500}) do
		browser.window.size = ns.Size(width, 800)
		browser.actions.subscriptions()
		local x, y = emptyPane()
		for _, place in ipairs({{"playlists", "Playlists"}, {"channels", "Channels"}}) do
			browser.actions[place[1]]()
			local px, py = emptyPane()
			t.expect(math.abs(px - x) <= 1, "matches subscription horizontal center")
			t.expect(math.abs(py - y) <= 1, "matches subscription vertical center")
			t.assertEqual(browser.window.title, place[2])
			t.expect(toolbarItem(browser, "createLibraryItem") ~= nil, "empty management pages retain their toolbar actions")
		end
	end
end
do
	local channel = {id = "test-channel", title = "ABC News", uploads = "test-uploads", description = "Channel description"}
	local originalChannels, originalUploads, originalDetails = api.channels, api.uploads, api.withPlaybackDetails
	api.channels = function(_, _, done) done({channel}) end
	api.uploads = function(_, _, done) done({gaming}) end
	api.withPlaybackDetails = function(_, rows, done) done(rows) end
	browser:show("channel", {channel = channel.id, title = channel.title})
	t.assertEqual(browser.window.title, "ABC News")
	t.assertEqual(browser.window.titleVisibility, 1)
	t.expect(findLabel(browser.page.template.view, "ABC News") == nil, "no duplicate channel heading")
	t.assertEqual(toolbarItem(browser, "channelSubscribe").label, "Subscribe")
	t.assertEqual(toolbarItem(browser, "channelYouTube").view.accessibilityLabel, "Open on YouTube")
	api.channels, api.uploads, api.withPlaybackDetails = originalChannels, originalUploads, originalDetails
end
browser.actions.history()
t.assertEqual(browser.window.title, "History")
t.assertEqual(browser.window.titleVisibility, 1)
t.assertEqual(toolbarItem(browser, "clearHistory").label, "Clear History…")
remote["playlist-items"] = {{id = "test-item", playlistId = "watch-later", videoId = gaming.id, createdAt = "2026-01-01"}}
api.videos = function(_, ids, done) done(#ids == 1 and {gaming} or {}) end
app:loadAccount()
browser.actions.watchLater()
local contextItems = assert(browser.page.actions["context-" .. gaming.id])()
t.assertEqual(contextItems[1].title, "Remove from Watch Later")
contextItems[1].action()
t.assertEqual(#remote["playlist-items"], 0, "the menu removes only the saved entry")
t.assertEqual(#shown(browser).rows, 0, "the removed video leaves the page without asking YouTube again")
local undoButton = assert(browser.page.refs.undoVideoRemoval, "Undo stays visible when the last video was removed")
ns._invokeAction(undoButton)
t.expect(remote["playlist-items"][1].videoId == gaming.id and browser.page.refs.undoVideoRemoval == nil,
	"Undo restores the video and clears the notice")
t.assertEqual(shown(browser).rows[1].id, gaming.id, "the restored video returns to its place")
browser.window:close()

local _, cardRefs = xml.renderFile("apps/youtube/views/components/VideoCard.etlua", {
	video = gaming, resources = app.resources, menuAction = "dismiss", menuTitle = "Not interested",
	actions = {["play-" .. gaming.id] = function() end, ["dismiss-" .. gaming.id] = function() end,
		["context-" .. gaming.id] = function() return {{title = "Not interested", action = function() end}} end},
}, ns)
t.expect(cardRefs["videoMenu-" .. gaming.id] ~= nil and cardRefs["overlay-" .. gaming.id] == nil,
	"cards use an accessible More menu with no direct Remove button")

api.withPlaybackDetails = function(_, rows, done) done(rows) end
local publicTab = app:newTab()
app:play({id = channelRows[1].id, title = "Currently playing", channel = "AB", channelId = channelFixture.id}, publicTab, channelRows)
local currentPlayer = publicTab.player
t.expect(publicTab.window:workspaceState().hasSidebarToggle, "the watch toolbar still lets users show or hide the sidebar")
native._invokeAction(currentPlayer.suggestions.refs["category-suggested"])
t.expect(not publicTab.watching and publicTab.page.refs.videos ~= nil, "Suggested opens the full video grid")
t.assertEqual(publicTab.window.title, "Suggested")
t.assertEqual(location(publicTab), "/suggested/" .. channelRows[1].id)
t.assertEqual(#shown(publicTab).rows, 6, "opening all Suggested shows the same videos")
publicTab.actions.back()
t.expect(publicTab.watching and currentPlayer.video.id == channelRows[1].id, "Back from Suggested returns to the same player")
local channelShelf = assert(currentPlayer.channelShelf.refs.shelf1)
t.expect(findLabel(currentPlayer.channelShelf.view, "More From AB") ~= nil)
t.assertEqual(#channelShelf.documentView.subviews, 6, "More From excludes the playing video and shows other uploads")
local ready = app.sync.ready
app.sync.ready = false
native._invokeAction(currentPlayer.channelShelf.refs["category-channel"])
t.expect(not publicTab.watching and publicTab.destination == "channel", "More From opens the public channel page")
t.assertEqual(publicTab.page.request.state, "results", "public channel browsing does not require the Appwrite library")
t.assertEqual(publicTab.window.title, "AB")
publicTab.actions.back()
t.expect(publicTab.watching and publicTab.player == currentPlayer, "Back from the channel reuses the player")
do
	local refs = currentPlayer.bar.refs
	t.expect(not refs.watchSubscribe.enabled and not refs.watchSave.enabled and not refs.like.enabled and not refs.dislike.enabled,
		"account actions are disabled while the library is unavailable")
	t.expect(refs.watchChannel.enabled and refs.share.enabled, "public video actions remain available")
end
app.sync.ready = ready
app:play({id = "aqz-KE-bpKQ", title = "Video without a channel"}, publicTab)
t.expect(currentPlayer.bar.refs.watchSave.enabled and currentPlayer.bar.refs.like.enabled, "account actions return with the library")
t.expect(currentPlayer.refs.moreFromChannel.hidden, "switching to a video without a channel hides the old shelf")
local shortsFeed, shortsRequests = {}, 0
for i = 1, 16 do
	table.insert(shortsFeed, {id = string.format("short%06d", i), title = "Short " .. i, channel = "Short channel", isShort = true})
end
api.shorts = function(_, done) shortsRequests = shortsRequests + 1; done(shortsFeed) end
selectSidebar(publicTab, "shorts")
t.assertEqual(location(publicTab), "/shorts")
t.assertEqual(publicTab.window.title, "Shorts")
t.assertEqual(publicTab.navigation.selected, "shorts")
publicTab.window.size = ns.Size(1000, 660)
publicTab.window:layout(1000)
local portraitShelf, moreShorts = publicTab.page.refs.shelf1, publicTab.page.refs.shelf2
local firstCard = assert(publicTab.page.refs["short-" .. shortsFeed[1].id])
t.expect(portraitShelf and moreShorts and not publicTab.page.refs.shortsGrid, "Shorts starts on the shelf view")
t.assertSize(firstCard, 144, 256, "Shorts shelf cards are 9:16")
t.expect(findLabel(publicTab.page.template.view, "Short 1") == nil, "the portrait shelves have no visible video labels")
t.assertEqual(#portraitShelf.documentView.subviews, 10)
t.assertEqual(#moreShorts.documentView.subviews, 6, "each result appears in one shelf")
t.assertEqual(native._testScrollWheel(firstCard, -15, -1), publicTab.page.refs.pageScroll,
	"vertical motion over Shorts shelves scrolls the page")
t.assertEqual(native._testScrollWheel(firstCard, -1, -15), portraitShelf, "horizontal motion scrolls just the shelf")
native._invokeAction(publicTab.page.refs["category-popular"])
t.expect(publicTab.page.refs.shortsGrid ~= nil and publicTab.page.refs.videos == nil, "a shelf opens a portrait grid")
t.assertEqual(location(publicTab), "/shortsShelf/popular")
t.assertEqual(publicTab.window.title, "Popular Shorts")
t.assertEqual(publicTab.navigation.selected, "shorts")
t.assertEqual(#shown(publicTab).rows, 10)
t.expect(findLabel(publicTab.page.template.view, "Short 1") == nil, "the portrait grid has no visible video labels")
publicTab.actions.back()
t.expect(publicTab.page.refs.shelf2 ~= nil and publicTab.window.title == "Shorts", "Back returns to the Shorts shelves")
native._invokeAction(publicTab.page.refs["category-more"])
t.assertEqual(location(publicTab), "/shortsShelf/more")
t.assertEqual(#shown(publicTab).rows, 6)
publicTab.actions.back()
publicTab.page.actions["play-" .. shortsFeed[1].id]()
publicTab.window.size = ns.Size(1000, 660)
publicTab.window:layout(1000)
local portrait = currentPlayer.refs.playerViewport.frame.size
local activeWebView = currentPlayer.refs.web
local leftSlot, rightSlot = currentPlayer.refs.previousShort, currentPlayer.refs.nextShort
local viewport = currentPlayer.refs.playerViewport
t.expect(portrait.width >= 200 and math.abs(portrait.width * 16 - portrait.height * 9) < 1,
	"Shorts use a portrait embed viewport with a playable width")
local shortPane, shortFrame = currentPlayer.refs.watchScroll.frameInWindow, viewport.frameInWindow
t.expect(math.abs(shortPane.origin.y + shortPane.size.height - shortFrame.origin.y - shortFrame.size.height
	- tonumber(app.resources.pagePadding)) <= 1,
	"the rounded Short keeps its page padding without the toolbar gap")
t.expect(currentPlayer.refs.suggestions.hidden and currentPlayer.refs.moreFromChannel.hidden,
	"Shorts do not show normal watch shelves")
t.expect(not currentPlayer.refs.previousShortButton, "the pager does not wrap at the start")
t.expect(math.abs(leftSlot.frame.size.width - rightSlot.frame.size.width) <= 0.01,
	"the vacant left slot keeps the player centered")
t.expect(leftSlot.frameInWindow.origin.x < viewport.frameInWindow.origin.x and rightSlot.frameInWindow.origin.x > viewport.frameInWindow.origin.x,
	"thumbnail slots flank the player")
t.expect(not currentPlayer.refs.shortPosition, "the pager has no page count")
local nextShort = assert(currentPlayer.refs.nextShortButton)
t.assertEqual(nextShort.accessibilityLabel, "Play Short: Short 2, Short channel")
native._invokeAction(nextShort)
t.assertEqual(currentPlayer.video.id, shortsFeed[2].id)
t.assertEqual(currentPlayer.refs.web, activeWebView, "changing pages reuses the only player")
t.assertEqual(currentPlayer.refs.previousShortButton.accessibilityLabel, "Play Short: Short 1, Short channel")
t.assertEqual(currentPlayer.refs.nextShortButton.accessibilityLabel, "Play Short: Short 3, Short channel")
t.assertEqual(currentPlayer.refs.nextShortButton, nextShort, "the Next control keeps its identity as the queue advances")
local function checkShortCardSizes()
	local center = currentPlayer.refs.playerViewport.frame.size
	for _, side in ipairs({currentPlayer.refs.previousShort, currentPlayer.refs.nextShort}) do
		local thumbnail = side.frame.size
		t.expect(math.abs(thumbnail.width - center.width) <= 0.01 and math.abs(thumbnail.height - center.height) <= 0.01,
			("neighbor thumbnail %.1f×%.1f matches the portrait player %.1f×%.1f")
				:format(thumbnail.width, thumbnail.height, center.width, center.height))
	end
end
checkShortCardSizes()
local function checkShortFit()
	local frame = currentPlayer.refs.web.frameInWindow
	local pane = currentPlayer.refs.watchScroll.frameInWindow
	t.expect(currentPlayer.refs.web.frame.size.width >= 200 and math.abs(frame.size.height + tonumber(app.resources.pagePadding) - pane.size.height) < 0.01,
		"a Short fits below its top padding and keeps its playable minimum width")
	t.expect(math.abs(frame.origin.x + frame.size.width / 2 - pane.origin.x - pane.size.width / 2) < 0.01,
		"the Short stays centered when height limits the portrait cards")
	t.expect(math.abs(frame.origin.y - pane.origin.y) <= 0.5, "the entire Short stays visible")
end
publicTab.window.size = ns.Size(1000, 330)
publicTab.window:layout(1000)
checkShortFit()
checkShortCardSizes()
publicTab.window.size = ns.Size(620, 420)
publicTab.window:layout(620)
local compact = currentPlayer.refs.playerViewport.frame.size
local rowFrame = currentPlayer.refs.playerRow.frame
t.expect(compact.width >= 200 and rowFrame.origin.x < 0 and currentPlayer.refs.playerArea.clipsToBounds,
	"the player stays usable while the neighbors peek in at compact widths")
checkShortCardSizes()
native._invokeAction(currentPlayer.refs.previousShortButton)
t.assertEqual(currentPlayer.video.id, shortsFeed[1].id, "the previous thumbnail also selects a page")
app:play(shortsFeed[#shortsFeed], publicTab, shortsFeed)
t.expect(currentPlayer.refs.previousShortButton and not currentPlayer.refs.nextShortButton,
	"the pager does not wrap at the end")
publicTab.window.size = ns.Size(1220, 760)
publicTab.window:layout(1220)
t.assertEqual(currentPlayer.refs.playerViewport.frame.origin.y, 0,
	"the player row does not add vertical padding when the window grows")
app:play(shortsFeed[3], publicTab, {shortsFeed[3], channelRows[2]})
t.expect(not currentPlayer.refs.previousShort and not currentPlayer.refs.nextShort,
	"a single Short has no pager")
publicTab.window.size = ns.Size(1000, 330)
publicTab.window:layout(1000)
checkShortFit()
publicTab.window.size = ns.Size(1000, 660)
local mixed = {shortsFeed[3], channelRows[2], channelRows[3]}
app:play({id = channelRows[1].id, title = "Normal video", channelId = channelFixture.id}, publicTab, mixed)
publicTab.window:layout(1000)
t.expect(findLabel(currentPlayer.suggestions.view, "Short 3") == nil, "the normal watch shelf never shows detected Shorts")
t.assertEqual(#currentPlayer.suggestions.refs.shelf1.documentView.subviews, 2)
t.expect(not currentPlayer.refs.nextShort and not currentPlayer.refs.suggestions.hidden,
	"switching back restores the regular watch layout")
t.assertEqual(currentPlayer.refs.web, activeWebView, "switching formats reuses the player")
t.expect(math.abs(currentPlayer.refs.web.frame.size.width * 9 - currentPlayer.refs.web.frame.size.height * 16) < 1)
publicTab.actions.shorts()
t.assertEqual(shortsRequests, 1, "reopening the Shorts feed reuses a short-lived result")
local firstShort = shortsFeed[1]
publicTab.page.actions["play-" .. firstShort.id]()
local detailsView = publicTab.player.details.view
native._invokeAction(detailsView.refs["commentAuthor-test-comment"])
t.expect(not publicTab.watching and publicTab.destination == "channel", "the comment author's link opens the channel")
t.assertEqual(publicTab.page.request.args.channel, "UC-test-channel")
publicTab.actions.back()
t.expect(publicTab.watching and publicTab.player.details.view == detailsView, "Back returns to the same comments")
native._invokeAction(detailsView.refs["replyToggle-test-comment"])
local replyAuthor = assert(detailsView.refs["commentAuthor-test-reply-1"])
t.assertEqual(replyAuthor.accessibilityLabel, "Open channel: Viewer 1")
t.expect(not detailsView.actions["author-test-reply-2"], "a reply with no channel ID is not a link")
native._invokeAction(replyAuthor)
t.assertEqual(publicTab.page.request.args.channel, "UC-test-channel", "reply authors open the same native channel route")
publicTab.actions.back()
t.expect(detailsView.refs["replyThread-test-comment"] ~= nil, "Back preserves the expanded reply thread")
app:closeTab(publicTab)

local savedSearch, savedLoad = api.search, WebPage.loadURL
api.search = function(_, _, done) done({}) end
WebPage.loadURL = function() end
local searchFromVideo = app:newTab()
app:play({id = "M7lc1UVf-VE", title = "Watch while searching"}, searchFromVideo)
t.expect(not toolbarItem(searchFromVideo, "youtubeSearch", true), "a video from Home has no search field")
searchFromVideo.actions.searchPage()
t.expect(not searchFromVideo.watching and searchFromVideo.destination == "search", "the Search command opens the Search page")
local field = toolbarItem(searchFromVideo, "youtubeSearch").searchField
t.assertEqual(field.stringValue, "", "a new search starts empty")
native._textFieldTestInput(field, "  music from playback  ")
t.expect(native._textFieldTestCommand(field, "submit"), "Return submits the search")
t.assertEqual(searchFromVideo.page.request.args.query, "music from playback", "the submitted search is trimmed")
searchFromVideo.actions.back()
searchFromVideo.actions.back()
t.expect(searchFromVideo.watching and searchFromVideo.player.video.id == "M7lc1UVf-VE", "Back restores the video")
t.expect(not toolbarItem(searchFromVideo, "youtubeSearch", true), "Back to the video takes the search field away")
searchFromVideo.actions.shorts()
t.expect(not toolbarItem(searchFromVideo, "youtubeSearch", true), "Shorts has no search field")
app:closeTab(searchFromVideo)
api.search, WebPage.loadURL = savedSearch, savedLoad
WebPage.loadURL = originalLoad

os.exit(t.summary() and 0 or 1)
