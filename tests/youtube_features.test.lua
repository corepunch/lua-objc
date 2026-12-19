_G.__headless = true
local WebPage = require("ui.webpage")
local originalLoad = WebPage.loadURL
WebPage.loadURL = function() end
local t = require("TestKit")
local ns = require("AppKit")
local native = require("AppKitNative")
local Model = require("data.model")
local Controller = require("apps.youtube.Controller")
local Fake = require("tests.support.youtube")
local LocalLibrary = require("apps.youtube.flows.LocalLibrary")
local function shown(tab) return tab.page.request:data({}) end
local function video(id, channelId, category, date)
	return {id = "video-" .. id, videoId = id, title = "Video " .. id, channelId = channelId, channel = channelId,
		category = category, thumbnail = "", publishedAt = date or "2026-12-01T00:00:00Z", duration = "3:20"}
end
local sample = video("M7lc1UVf-VE", "UC-example", "Education")
sample.id = sample.videoId
local remote = {
	playlists = {{id = "lessons", name = "Lessons"}},
	["playlist-items"] = {{id = "item", playlistId = "watch-later", videoId = sample.id}},
	["subscription-groups"] = {{id = "learning", name = "Learning", channelIds = {sample.channelId}}},
	preferences = {{id = "preferences", historyEnabled = false, interests = {"Education"}}},
	subscriptions = {{id = "subscription", channelId = sample.channelId}},
}
local videoRequests, channelRequests = {}, {}
local api = {
	popular = function(_, done) done({}) end,
	videos = function(_, ids, done) table.insert(videoRequests, ids); done(#ids > 0 and {sample} or {}) end,
	channels = function(_, ids, done)
		table.insert(channelRequests, ids)
		done({{id = sample.channelId, title = "Example Channel", description = "A channel.", uploads = "uploads"}})
	end,
	uploads = function(_, _, done) done({sample}) end,
	uploadPlaylists = function(_, _, done) done({"uploads"}) end,
	withPlaybackDetails = function(_, rows, done) done(rows) end,
	videoDetails = function(_, _, done) done({description = ""}) end,
	comments = function(_, _, _, _, done) done({}) end,
}
local fake = Fake.new({tables = remote, account = {user = {id = "alice", anonymous = true}}})
fake.recommend = function()
	return {{id = sample.id, title = "A lesson", channelId = "UC-example", channel = "Example",
		thumbnail = "", category = "Education", publishedAt = "2026-12-01T00:00:00Z"}}
end
local function saved(playlistId) return Fake.rows(fake, "playlist-items", {playlistId = playlistId, videoId = sample.id})[1] end
local library = {load = function() return {} end, accepted = function() return true end, loadHistory = function() return {} end,
	save = function() return true end, saveHistory = function() return true end}
local app = Controller.new(api, fake.backend, library)
app:createWindow()
local tab = app.tabs[1]
t.expect(app.sync.ready, "the account's rows load with the account")
t.assertEqual(fake.executions, 0, "launch does not ask the server for recommendations")
for _, request in ipairs(fake.sent) do t.assertEqual(request.method, "GET", "launch only reads the account's rows") end
tab.actions.forYou()
t.assertEqual(fake.executions, 1, "For You is the one request to the app's own function")
t.assertEqual(tab.page.request.state, "results")
t.assertEqual(shown(tab).rows[1].id, sample.id)
t.expect(tab.page.refs.videos ~= nil, "discovery renders the grid")
t.expect(tab.page.refs.youtubeAttribution ~= nil, "discovery keeps YouTube attribution as before")
local function toolbarItem(id)
	for _, item in ipairs(tab.window.toolbar.items) do
		if item.itemIdentifier == id then return item end
	end
end
local function imageIn(view)
	if view.className == "LuaAsyncImageView" then return view end
	for _, child in ipairs(view.subviews) do local found = imageIn(child); if found then return found end end
end
local function overlayIn(view)
	if view.className == "NSPopUpButton" then return view end
	for _, child in ipairs(view.subviews) do local found = overlayIn(child); if found then return found end end
end
for _, width in ipairs({620, 1000, 1500}) do
	tab.window.size = ns.Size(width, 800)
	native._appkitLayout(tab.window)
	local image = assert(imageIn(tab.page.refs.videos))
	t.assertEqual(image.frame.size.height, math.ceil(image.frame.size.width / tonumber(app.resources.videoRatio)),
		"feature actions reserve footer space without collapsing or distorting thumbnails")
	t.expect(image.frame.size.height > 0)
	local overlay = assert(overlayIn(tab.page.refs.videos))
	local icon = assert(overlay.image)
	t.expect(icon.size.height > icon.size.width, "More has a vertical ellipsis")
	local buttonFrame, imageFrame = overlay.frameInWindow, image.frameInWindow
	t.expect(buttonFrame.origin.x >= imageFrame.origin.x and buttonFrame.origin.x + buttonFrame.size.width <= imageFrame.origin.x + imageFrame.size.width
		and buttonFrame.origin.y + buttonFrame.size.height <= imageFrame.origin.y,
		"More sits in the metadata row, below the thumbnail")
end
t.assertEqual(tab.navigation.selected, "forYou")
tab.actions.watchLater()
t.assertEqual(shown(tab).rows[1].id, sample.id)
t.assertEqual(videoRequests[1][1], sample.id, "saved IDs are hydrated with current YouTube data")
app:play(sample, tab)
t.expect(tab.watching)
local bar = tab.player.bar
t.expect(bar.refs.watchChannel.enabled, "the channel opens from the watch controls")
native._invokeAction(bar.refs.videoChannel)
t.assertEqual(tab.destination, "channel", "the channel name under the video opens its in-app page")
t.assertEqual(tab.window.title, "Example Channel")
t.assertEqual(shown(tab).rows[1].id, sample.id)
tab.actions.back()
t.expect(tab.watching and tab.player.video == sample, "Back returns to the same video")
t.assertEqual(#Fake.rows(fake, "watch-events"), 0, "opening a video does not upload history without consent")
local function chooseLessons()
	local menu = bar.refs.watchSave
	t.assertEqual(menu.menu.itemArray[3].title, "Lessons")
	menu:selectIndex(2)
	native._invokeAction(menu)
end
chooseLessons()
t.expect(saved("lessons"), "the Save menu saves to the chosen playlist")
t.assertEqual(fake.permissions[saved("lessons").id][1], 'read("user:alice")', "a saved item is private to its owner")
t.expect(bar.refs.watchSave.menu.itemArray[3].state == 1, "the menu checks the playlist at once")
chooseLessons()
t.expect(not saved("lessons"), "choosing a checked playlist takes the video out")
tab.player.actions.watchLater()
t.expect(not saved("watch-later"), "Watch Later takes a saved video out")
tab.actions.back()
t.assertEqual(tab.destination, "watchLater", "Back returns to the originating library page")
t.assertEqual(#shown(tab).rows, 0, "the removed saved video disappears")
app:openSettings()
t.expect(app.settings.template.refs.historyOptIn ~= nil, "discovery preferences live in Settings")
local beforeCancel = #fake.sent
app.settings.actions.historyPersonalization(true)
app.settings.window:close()
t.assertEqual(#fake.sent, beforeCancel, "closing Settings does not save an unconfirmed draft")
t.assertEqual(tab.destination, "watchLater", "preferences do not replace the media page")
LocalLibrary({app = tab.app}):visit(sample)
t.assertEqual(#Fake.rows(fake, "watch-events"), 0, "history stays on this Mac until the person opts in")
app:openSettings()
app.settings.actions.historyPersonalization(true)
app.settings.actions.saveDiscovery()
t.expect(remote.preferences[1].historyEnabled and remote.preferences[1].interests[1] == "Education",
	"saving Settings updates the account's one preferences row")
LocalLibrary({app = tab.app}):visit(sample)
LocalLibrary({app = tab.app}):visit(sample)
t.assertEqual(#Fake.rows(fake, "watch-events", {videoId = sample.id, channelId = sample.channelId}), 1,
	"history uploads only after an explicit opt-in, once per video")
app.settings.actions.historyPersonalization(false)
app.settings.actions.saveDiscovery()
t.assertEqual(#Fake.rows(fake, "watch-events"), 0, "turning history personalization off deletes the synced events")
app.settings.window:close()
tab:show("channel", {channel = sample.channelId})
t.assertEqual(tab.window.title, "Example Channel", "a channel is titled by YouTube's name for it")
t.assertEqual(shown(tab).rows[1].id, sample.id)
t.assertEqual(tab.navigation.selected, "channels")
tab.actions.playlists()
tab.page.actions.newPlaylist()
t.expect(tab.sheets.refs.nameField ~= nil, "playlist creation uses a native sheet")
t.expect(tab.sheets.sheet.size.height < 180, "a one-field playlist popup does not reserve unused vertical space")
tab.sheets.actions.cancel()
tab:show("playlist", {playlist = "lessons"})
t.expect(toolbarItem("editLibraryItem") ~= nil, "rename is a native toolbar action")
tab.page.actions.renamePlaylist()
t.expect(tab.sheets.refs.nameField ~= nil, "rename opens a native sheet")
t.expect(tab.sheets.sheet.size.height < 180, "rename remains a compact one-field popup")
tab.sheets.actions.editName("Renamed")
tab.sheets.actions.confirm()
t.assertEqual(remote.playlists[1].name, "Renamed", "rename saves the popup draft")
t.assertEqual(tab.window.title, "Renamed", "the page shows the new name at once")
for _, width in ipairs({620, 1000, 1500}) do
	tab.window.size = ns.Size(width, 800)
	tab.actions.playlists()
	native._appkitLayout(tab.window)
	t.expect(tab.page.refs.libraryRows ~= nil and tab.sheets.sheet == nil, "library management stays inline")
	tab:show("forYou")
	tab.page.request.state = "loading"
	tab:refresh()
	native._appkitLayout(tab.window)
	local status, statusPane = tab.page.refs.pageStatus.frameInWindow, tab.page.refs.pageStatusPane.frameInWindow
	t.expect(math.abs((status.origin.x + status.size.width / 2) - (statusPane.origin.x + statusPane.size.width / 2)) <= 1,
		"loading is horizontally centered")
	t.expect(math.abs((status.origin.y + status.size.height / 2) - (statusPane.origin.y + statusPane.size.height / 2)) <= 1,
		"loading is vertically centered")
end
tab.actions.playlists()
tab.page.actions.newPlaylist()
tab.sheets.actions.editName("   ")
tab.sheets.actions.confirm()
t.expect(#remote.playlists == 1 and tab.page.refs.pageFailure ~= nil, "a blank name is refused before anything is sent")
tab.page.actions.newPlaylist()
tab.sheets.actions.editName("  Tutorials ")
tab.sheets.actions.confirm()
t.assertEqual(remote.playlists[#remote.playlists].name, "Tutorials", "a new playlist is saved with its trimmed name")
t.expect(tab.page.refs.pageFailure == nil and tab.page.actions["playlist-" .. remote.playlists[#remote.playlists].id] ~= nil,
	"the new playlist is listed at once")
tab.actions.channels()
local content = assert(tab.page.refs.libraryRows)
native._appkitLayout(tab.window)
local navigationRows = {}
local function collectRows(view)
	if view.className == "LuaContentButton" then table.insert(navigationRows, view) end
	for _, child in ipairs(view.subviews) do collectRows(child) end
end
collectRows(content)
local first, second = navigationRows[1].subviews[1].subviews, navigationRows[2].subviews[1].subviews
t.assertEqual(first[1].frameInWindow.origin.x + first[1].frame.size.width / 2,
	second[1].frameInWindow.origin.x + second[1].frame.size.width / 2, "different channel and group symbols share one center line")
t.assertEqual(first[2].frameInWindow.origin.x, second[2].frameInWindow.origin.x, "channel and group labels share one leading edge")
tab:show("group", {group = "learning"})
tab.page.actions.editGroup()
t.expect(tab.sheets.refs.nameField ~= nil, "group editing is presented as a sheet above its video grid")
beforeCancel = #fake.sent
tab.sheets.actions["membership-" .. sample.channelId](false)
tab.sheets.actions.cancel()
t.assertEqual(#fake.sent, beforeCancel, "canceling group editing preserves membership")
tab.page.actions.editGroup()
tab.sheets.actions["membership-" .. sample.channelId](false)
tab.sheets.actions.confirm()
t.assertEqual(#remote["subscription-groups"][1].channelIds, 0, "group toggles update membership")

-- For You: a dismissed video leaves at once. A change the server refuses is
-- undone in the store, and the page says why.
tab.actions.forYou()
local asked = fake.executions
tab.page.actions["context-" .. sample.id]()[1].action()
t.expect(#shown(tab).rows == 0 and #Fake.rows(fake, "video-dismissals", {videoId = sample.id}) == 1,
	"Not interested saves the dismissal and removes the video")
t.assertEqual(fake.executions, asked, "a dismissal does not ask the server to rank again")
remote["video-dismissals"] = {}
app:loadAccount()
tab.actions.forYou()
fake.refuse = function(request, path)
	if request.method ~= "GET" and path:find("/rows", 1, true) then return "The server is unavailable." end
end
fake.hold = true
tab.page.actions["context-" .. sample.id]()[1].action()
t.assertEqual(#shown(tab).rows, 0, "the video leaves before the server answers")
fake.release()
fake.refuse = nil
t.assertEqual(#Fake.rows(fake, "video-dismissals"), 0)
t.assertEqual(tab.page.refs.pageFailure.text, "The server is unavailable.", "the page says what the server refused")
t.assertEqual(shown(tab).rows[1].id, sample.id, "the video the server did not dismiss is back")

-- Unsubscribing takes the channel out of its groups.
remote["subscription-groups"][1].channelIds = {sample.channelId}
app:loadAccount()
tab:show("channel", {channel = sample.channelId})
tab.page.actions.subscribeChannel()
t.expect(#remote.subscriptions == 0 and #remote["subscription-groups"][1].channelIds == 0,
	"a group lists subscribed channels only")
tab.actions.searchPage()
t.assertEqual(tab.destination, "search", "ordinary Search replaces library pages")
app:closeTab(tab)
WebPage.loadURL = originalLoad
os.exit(t.summary() and 0 or 1)
