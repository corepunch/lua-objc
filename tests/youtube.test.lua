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
ns.Credentials.get = function(account)
	t.assertEqual(account, "youtube.dataApiKey", "read the app's Keychain entry")
	return "fixture-keychain-key"
end
t.assertEqual(Controller.new().api.apiKey, "fixture-keychain-key", "load the stored key on launch")
keyOverride = "fixture-env-key"
t.assertEqual(Controller.new().api.apiKey, "fixture-env-key", "the environment can override the stored key")
os.getenv, ns.Credentials.get = originalGetenv, originalCredentialGet

local function rightEdge(view)
	local frame = view.frameInWindow
	return frame.origin.x + frame.size.width
end

local function navigationItems(window)
	for _, item in ipairs(window.toolbar.items) do
		t.expect(item.itemIdentifier ~= "youtubeBrand", "YouTube attribution is outside the toolbar")
	end
	local group = window.toolbar.items[1]
	t.assertEqual(group.itemIdentifier, "history", "the native toolbar group leads the toolbar")
	local back, forward = table.unpack(group.subitems)
	t.assertEqual(back.itemIdentifier, "back", "Back leads the navigation pair")
	t.assertEqual(forward.itemIdentifier, "forward", "Forward sits beside Back")
	t.expect(group.navigational and group.bordered, "the native group provides one navigation capsule")
	t.expect(back.image ~= nil and forward.image ~= nil, "both directions display a chevron")
	return back, forward
end

local function newTabItem(window)
	local items = window.toolbar.items
	local button = items[#items - 1]
	t.assertEqual(button.itemIdentifier, "newTab", "New Search Tab sits immediately before the account control")
	t.assertEqual(button.visibilityPriority, items[#items].visibilityPriority,
		"New Search Tab and the account control share the same toolbar visibility priority")
	return button
end

local queued = {}
local function http(request, done)
	if request.url:find("part=contentDetails,player", 1, true) then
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
api.durations = false
local signInDone
local fakeAccount = {signIn = function(_, done) signInDone = done end}
local savedMarks = {}
local fakeLibrary = {
	load = function() return savedMarks end,
	save = function(_, rows) savedMarks = rows; return true end,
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
local searchBack, searchForward = navigationItems(first.window)
t.expect(not searchBack.enabled and not searchForward.enabled, "the first search has no navigation yet")
t.assertEqual(first.window.toolbar.centeredItemIdentifier, "youtubeSearch",
	"the results toolbar centers the native search field")
t.assertEqual(first.refs.accountButton.title, "Sign in", "the account button displays a sign-in label")
t.expect(first.refs.accountButton.image ~= nil and first.refs.accountButton.bordered,
	"the sign-in button has a native border and account symbol")
t.assertEqual(first.refs.accountButton.accessibilityLabel, "Sign in with Google")
t.expect(first.results.refs.youtubeAttribution == nil, "empty results show no attribution badge")
t.assertEqual(app.player, nil, "launch has no WebView")
t.assertEqual(first.page:data().state, "empty", "launch opens the browse page")
t.expect(not first.window.tabGroup.tabBarVisible, "the native tab bar is hidden in a single-tab window")
t.expect(not native._textFieldTestCommand(first.refs.query, "moveDown"), "native search keeps other key commands")
native._textFieldTestInput(first.refs.query, "  café & sound  ")
t.expect(native._textFieldTestCommand(first.refs.query, "submit"), "Return submits the XML search field")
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
		{"id":{"videoId":"jNQXAC9IVRw"},"snippet":{"title":"Excluded video"}},
		{"id":{"videoId":"aqz-KE-bpKQ"},"snippet":{"title":"Short portrait video"}},
		{"id":{"videoId":"invalid/URL"},"snippet":{"title":"Bad ID"}}
	]}
]]})
t.assertEqual(first.page:data().state, "results")
t.assertEqual(#first.page:data().rows, 1)
t.assertEqual(first.page:data().rows[1].title, "Cats & dogs 🐱")
t.assertEqual(first.page:data().rows[1].thumbnail, "https://i.ytimg.com/vi/M7lc1UVf-VE/mqdefault.jpg")
local count, created = native._lazyCollectionStats(first.results.refs.videos)
t.assertEqual(count, 1, "the result is in a native collection")
t.expect(not first.results.refs.videos.drawsBackground, "the grid inherits the window background")
t.assertEqual(first.results.refs.youtubeAttribution.accessibilityLabel, "Developed with YouTube, browse videos",
	"the visible grid has a clickable attribution badge")
t.assertEqual(created, 0, "offscreen cards are lazy")
first.window:layout(first.window.size.width)
t.assertSize(first.results.refs.youtubeAttribution, 200, 40, "the results badge uses the larger artwork")
t.assertEqual(rightEdge(first.results.refs.videos), rightEdge(first.window.contentView),
	"the results scroll view reaches the window's trailing edge")
t.assertEqual(tonumber(app.resources.gridMinimumColumnWidth), 300,
	"desktop browse uses a larger thumbnail width")
t.assertEqual(app.player, nil, "search results use no WebView")

native._invokeAction(newTabItem(first.window))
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
local player = assert(app.player)
t.assertEqual(player.window.contentMinSize.width, first.window.contentMinSize.width, "both tabs share a minimum width")
t.assertEqual(player.window.contentMinSize.height, first.window.contentMinSize.height, "both tabs share a minimum height")
local videoBack, videoForward = navigationItems(player.window)
t.expect(videoBack.enabled and not videoForward.enabled, "the video is at the forward end of the pair")
t.expect(app:canGoForward(first), "the source results can return to this video")
t.assertEqual(player.window.toolbar.centeredItemIdentifier, "youtubeSearch",
	"the video toolbar centers the native search field")
t.assertEqual(player.window.titleVisibility, 1, "the video toolbar hides the window title too")
t.assertEqual(player.window.title, "Cats & dogs 🐱", "the video tab keeps its title")
local web = assert(player.content.refs.web)
t.assertEqual(player.footer.refs.youtubeAttribution.accessibilityLabel, "Developed with YouTube, browse videos",
	"the video footer has a clickable attribution badge")
t.expect(player.footer.refs.watchLink == nil, "the embedded player provides its own YouTube link")
t.assertEqual(player.refs.accountButton.title, "Sign in", "the shared player has the account button too")
local previousSearchText = first.refs.query.stringValue
native._invokeAction(player.refs.accountButton)
t.expect(signInDone ~= nil, "the native toolbar button starts sign-in")
signInDone({name = "Example viewer", picture = "https://example.com/avatar.png"})
newTabItem(first.window)
local function accountItem(tab)
	return tab.window.toolbar.items[#tab.window.toolbar.items]
end
for _, tab in ipairs({first, player}) do
	local item = accountItem(tab)
	t.assertEqual(item.itemIdentifier, "accountProfile", "every tab reflects the connected account")
	t.assertEqual(item.view.accessibilityLabel, "Example viewer, Google account")
	t.expect(item.bordered and item.image ~= nil, "the native account button has a single image and system border")
end
t.assertEqual(first.refs.query.stringValue, previousSearchText, "the toolbar update keeps the existing search field")
t.assertEqual(first.page:data().state, "results", "the toolbar update keeps the search results")
native._invokeAction(accountItem(first).view)
t.assertEqual(accountItem(first).itemIdentifier, "signIn", "sign-out restores the button on the search tab")
t.assertEqual(accountItem(player).itemIdentifier, "signIn", "sign-out restores the button on the playback tab")
for _, size in ipairs({ns.Size(600, 330), ns.Size(1000, 660), ns.Size(1200, 420), ns.Size(850, 850)}) do
	player.window.size = size
	player.window:layout(size.width)
	t.assertSize(player.footer.refs.youtubeAttribution, 200, 40, "the playback badge stays readable while resizing")
	t.assertEqual(rightEdge(player.rail.view), rightEdge(player.window.contentView),
		"the video rail reaches the window's trailing edge after resizing")
	local view = web.frame.size
	t.expect(view.width > 0 and math.abs(view.width * 9 - view.height * 16) < 0.01,
		("the player fits 16:9 at %dx%d"):format(size.width, size.height))
	local playerFrame, footerFrame = player.refs.player.frame, player.refs.footer.frame
	local gap = tonumber(app.resources.cardSpacing)
	local column = player.refs.player.superview.frame.size
	local maxWidth = math.min(column.width, (column.height - footerFrame.size.height - gap) * 16 / 9)
	t.expect(math.abs(view.width - maxWidth) < 0.01, "the player uses the available width or height")
	t.expect(view.height >= 200, "the embedded player keeps its minimum viewport")
	t.expect(math.abs(playerFrame.origin.y - footerFrame.origin.y - footerFrame.size.height - gap) < 0.01,
		"video details sit directly below the resized frame")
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
t.expect(accountError:find("YOUTUBE_OAUTH_CLIENT_FILE", 1, true), "identify missing OAuth configuration")
local keychain = {
	[GoogleAccount.credentialEntry] = [[{"installed":{"client_id":"client+id","client_secret":"desktop-secret"}}]],
}
google.platform.Credentials = {
	get = function(entry) return keychain[entry] end,
	set = function(entry, value) keychain[entry] = value; return true end,
	remove = function(entry) keychain[entry] = nil; return true end,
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
local storedSession = ns.json_parse(keychain[GoogleAccount.sessionEntry])
t.assertEqual(storedSession.refresh, "fixture-refresh")
t.assertEqual(storedSession.access_token, nil, "only the refresh token persists")
local reopened = GoogleAccount.new(google.platform)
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
t.assertEqual(keychain[GoogleAccount.sessionEntry], nil, "a revoked session cannot restore again")
stop()
local previous = #requests
stop = google:signIn(complete)
stop()
t.expect(cancelled, "cancel stops the browser callback")
authorize("stale", "test_verifier", "http://127.0.0.1:1234/oauth/callback")
t.assertEqual(#requests, previous, "a late callback after cancellation is ignored")
t.assertEqual(player.video.id, "M7lc1UVf-VE")
t.assertEqual(#player.window.tabbedWindows, 2, "video is a tab in the source tab group")
t.expect(player.rail.view ~= nil, "the video tab has a separate thumbnail rail")
t.expect(web.suspendsMediaWhenHidden, "playback suspends when the tab is hidden")
t.assertEqual(navigations[1].url, "https://www.youtube.com/embed/M7lc1UVf-VE?autoplay=1")
t.assertEqual(navigations[1].headers.Referer, "https://org.luaobjc.youtube-browser")
native._invokeAction(videoBack)
t.expect(searchForward.enabled, "the Forward button is enabled when returning to the source")
native._invokeAction(searchForward)
t.assertEqual(#navigations, 1, "Back and Forward reuse playback without loading the video again")
app:play(first.page:data().rows[1])
t.assertEqual(#navigations, 1, "the current video keeps its position")
app:play({id = "aqz-KE-bpKQ", title = "Another video"})
t.assertEqual(player.window.title, "Another video", "switching videos updates the tab title")
t.assertEqual(app.player, player)
t.assertEqual(app.player.content.refs.web, web, "other videos reuse the same native player")
t.assertEqual(#navigations, 2)

t.expect(not native._textFieldTestCommand(player.refs.query, "moveDown"), "video search keeps other key commands")
native._textFieldTestInput(player.refs.query, "sound design")
t.expect(native._textFieldTestCommand(player.refs.query, "submit"), "Return submits from the video toolbar")
local fromVideo = app.tabs[2]
t.expect(not app:canGoForward(fromVideo), "unrelated results do not forward to the video")
t.assertEqual(#queued, 7, "video search goes straight to the query")
t.expect(queued[7].request.url:find("q=sound%20design", 1, true) ~= nil)
t.assertEqual(fromVideo.refs.query.stringValue, "sound design", "the results toolbar displays the submitted query")
t.assertEqual(#fromVideo.window.tabbedWindows, 3, "the search opens in the same window group")
queued[7].done({status = 200, body = '{"items":[]}'})
t.assertEqual(fromVideo.page:data().state, "empty")
t.assertEqual(first.page:data().state, "results", "the source results stay open")
t.assertEqual(app.player, player, "video search keeps the player")
fromVideo.window:close()
local function toolbarItem(tab, id)
	for _, item in ipairs(tab.window.toolbar.items) do
		if item.itemIdentifier == id then return item end
	end
	error("Toolbar item is missing: " .. id)
end
local playedID = player.video.id
native._invokeAction(toolbarItem(player, "like"))
t.expect(savedMarks[1].liked and not savedMarks[1].bookmarked, "Like stores a local mark")
native._invokeAction(toolbarItem(player, "bookmark"))
t.expect(savedMarks[1].liked and savedMarks[1].bookmarked, "bookmarking preserves the local like")
t.assertEqual(toolbarItem(player, "bookmark").label, "Remove Bookmark")
native._invokeAction(toolbarItem(first, "bookmarks"))
t.assertEqual(first.page:data().heading, "Bookmarks")
t.assertEqual(first.page:data().rows[1].id, playedID)
local oldClipboard, copied = ns.copyToClipboard
ns.copyToClipboard = function(url) copied = url end
native._invokeAction(toolbarItem(player, "copyLink"))
ns.copyToClipboard = oldClipboard
t.assertEqual(copied, YouTube.watchURL(playedID))
local reopenedLibrary = Controller.new(api, fakeAccount, fakeLibrary)
reopenedLibrary:createWindow()
local reopenedTab = reopenedLibrary.tabs[1]
native._invokeAction(toolbarItem(reopenedTab, "bookmarks"))
t.assertEqual(reopenedTab.page:data().rows[1].id, playedID, "bookmarks survive a fresh app instance")
native._invokeAction(reopenedTab.results.refs.youtubeAttribution)
t.expect(not reopenedTab.page:data().bookmarks, "the grid attribution opens YouTube browsing")
reopenedTab.window:close()
native._invokeAction(toolbarItem(player, "bookmark"))
t.assertEqual(first.page:data().state, "empty", "removing a bookmark updates the open bookmarks grid")
t.expect(savedMarks[1].liked and not savedMarks[1].bookmarked, "removing a bookmark keeps the local like")
native._invokeAction(player.footer.refs.youtubeAttribution)
t.expect(not first.page:data().bookmarks, "the playback attribution returns to YouTube browsing")
t.assertEqual(app.player, player, "following attribution preserves the shared player")
native._invokeAction(toolbarItem(first, "bookmarks"))
native._invokeAction(toolbarItem(player, "home"))
t.expect(first.page:data().browse, "Home opens Popular on YouTube from playback when signed out")
t.assertEqual(app.player, player, "Home keeps the shared playback tab available")

player.window:close()
t.assertEqual(app.player, nil, "closing playback releases its controller")
t.expect(not app:canGoForward(first), "closing playback clears the source's forward destination")
t.expect(not searchForward.enabled, "closing playback immediately disables Forward")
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
	t.expect(message:find("YOUTUBE_API_KEY", 1, true) ~= nil)
end)
t.assertEqual(#queued, 7, "missing key does not spend quota")
YouTube.new(http, ns.json_parse, "test"):popular(function(rows)
	t.assertEqual(rows[1].id, "M7lc1UVf-VE", "chart responses have a direct video ID")
	t.expect(not rows[1].isShort, "a three-minute landscape video stays visible")
	t.expect(rows[2].isShort, "three-minute square videos are filtered")
	t.expect(not rows[3].isShort, "three minutes and one second is outside the Shorts filter")
	t.expect(not rows[4].isShort, "live streams with no duration stay visible")
	t.expect(rows[5].isShort, "short videos with unknown aspect ratios are filtered")
end)
t.expect(queued[8].request.url:find("&chart=mostPopular", 1, true) ~= nil)
queued[8].done({status = 200, body = [[{"items":[
	{"id":"M7lc1UVf-VE","snippet":{"title":"Landscape"},"contentDetails":{"duration":"PT3M"},"player":{"embedWidth":"640","embedHeight":"360"}},
	{"id":"aqz-KE-bpKQ","snippet":{"title":"Square"},"contentDetails":{"duration":"PT3M"},"player":{"embedWidth":"640","embedHeight":"640"}},
	{"id":"fJ9rUzIMcZQ","snippet":{"title":"Long portrait"},"contentDetails":{"duration":"PT3M1S"},"player":{"embedWidth":"360","embedHeight":"640"}},
	{"id":"hT_nvWreIhg","snippet":{"title":"Live"},"contentDetails":{"duration":"P0D"}},
	{"id":"kXYiU_JCYtU","snippet":{"title":"Unknown aspect ratio"},"contentDetails":{"duration":"PT59S"}}
]}]]})
YouTube.new(http, ns.json_parse, "test"):durations({{id = "M7lc1UVf-VE"}, {id = "aqz-KE-bpKQ"}}, function(durations)
	t.assertEqual(durations["M7lc1UVf-VE"], "1:02:03")
	t.assertEqual(durations["aqz-KE-bpKQ"], "7:09")
end)
t.expect(queued[9].request.url:find("part=contentDetails&id=M7lc1UVf-VE%2Caqz-KE-bpKQ", 1, true) ~= nil,
	"the rail fetches all durations in one request")
queued[9].done({status = 200, body = [[{"items":[
	{"id":"M7lc1UVf-VE","contentDetails":{"duration":"PT1H2M3S"}},
	{"id":"aqz-KE-bpKQ","contentDetails":{"duration":"PT7M9S"}}
]}]]})

-- The test transport can still deliver a response after cancelling a request.
local pendingDetails, detailsCancelled
local filteredAPI = YouTube.new(function(request, done)
	if request.url:find("part=contentDetails,player", 1, true) then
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

local function findLabel(view, text)
	if view.className == "LuaLabel" and view.text == text then return view end
	for _, child in ipairs(view.subviews) do
		local label = findLabel(child, text)
		if label then return label end
	end
end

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

os.exit(t.summary() and 0 or 1)
