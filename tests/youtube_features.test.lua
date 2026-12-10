_G.__headless = true
local t = require("TestKit")
local ns = require("AppKit")
local native = require("AppKitNative")
local Model = require("data.model")
local Controller = require("apps.youtube.Controller")
local Discovery = require("apps.youtube.models.Discovery")
local Store = require("apps.youtube.Store")

local store = Store()
Model.bind(store)
local function video(id, channelId, category, date)
	return {id = "video-" .. id, videoId = id, title = "Video " .. id, channelId = channelId, channel = channelId,
		category = category, thumbnail = "", publishedAt = date or "2026-12-01T00:00:00Z", duration = "3:20"}
end
store["catalog-videos"] = {
	video("M7lc1UVf-VE", "subscribed", "News"), video("jNQXAC9IVRw", "interested", "Education"),
	video("aqz-KE-bpKQ", "watched", "Gaming"), video("aaaaaaaaaaa", "dismissed", "Education"),
	video("bbbbbbbbbbb", "disliked", "Education"), video("ccccccccccc", "liked", "Music"),
}
store.subscriptions = {{channelId = "subscribed"}}
store["video-ratings"] = {{videoId = "bbbbbbbbbbb", rating = "dislike"}, {videoId = "ccccccccccc", rating = "like"}}
store["video-dismissals"] = {{videoId = "aaaaaaaaaaa"}}
store.preferences = {{historyEnabled = false, interests = {"Education"}}}
store["watch-events"] = {{videoId = "aqz-KE-bpKQ", channelId = "watched"}}
local recommended = Discovery:recommendations()
t.assertEqual(#recommended, 4, "dismissed and disliked videos are excluded")
t.assertEqual(recommended[1].id, "M7lc1UVf-VE")
t.assertEqual(recommended[2].reason, "More from a channel you liked")
t.assertEqual(recommended[3].id, "jNQXAC9IVRw", "a short video is not filtered")
t.assertEqual(recommended[4].reason, "From the discovery catalog", "history is ignored without consent")
store.preferences[1].historyEnabled = true
t.assertEqual(Discovery:recommendations()[4].reason, "From a channel you watched")
t.assertEqual(#Discovery:recommendations("M7lc1UVf-VE"), 3, "the playing video is excluded")
t.expect(store["catalog-videos"][1].reason == nil, "recommendations do not mutate catalog records")
store["catalog-videos"] = {}
for index = 1, 10 do table.insert(store["catalog-videos"], video(string.format("%011d", index), "one", "News")) end
t.assertEqual(#Discovery:recommendations(), 3, "one channel cannot fill discovery")
store["catalog-videos"] = {}
t.assertEqual(#Discovery:recommendations(), 0)
for index = 1, 40 do table.insert(store["catalog-videos"], video(string.format("%011d", index), "channel-" .. index % 10, "News")) end
t.assertEqual(#Discovery:recommendations(), 24, "discovery has a bounded candidate count")
store["catalog-videos"] = {video("_abcdefghij", "first", "News"), video("-abcdefghij", "second", "News")}
local identifiers = Discovery:recommendations()
t.assertEqual(identifiers[1].id, "-abcdefghij", "cards use the YouTube ID, not the Appwrite row ID")
t.assertEqual(identifiers[2].id, "_abcdefghij", "leading underscores survive catalog normalization")
t.assertEqual(#Discovery:recommendations("_abcdefghij"), 1, "current video exclusion uses YouTube IDs")

local sample = video("M7lc1UVf-VE", "UC-example", "Education")
sample.id = sample.videoId
local remote = {
	playlists = {{id = "later", name = "Watch Later", kind = "watchLater"}, {id = "lessons", name = "Lessons", kind = "playlist"}},
	["playlist-items"] = {{id = "item", playlistId = "later", videoId = sample.id}},
	["subscription-groups"] = {{id = "learning", name = "Learning", channelIds = {sample.channelId}}}, preferences = {{id = "preferences", historyEnabled = false, interests = {"Education"}}},
	subscriptions = {{id = "subscription", channelId = sample.channelId}},
}
local commands, videoRequests, channelRequests = {}, {}, {}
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
local backend = {
	account = {user = {id = "alice", anonymous = true}},
	rows = {list = function(_, name, _, done) done(remote[name] or {}) end},
	client = {call = function(_, request, done)
		local input = ns.json_parse(request.body.body)
		table.insert(commands, input)
		if input.kind == "catalog" then
			return done({status = "completed", responseBody = '{"ok":true,"channels":[],"videos":[' ..
				'{"$id":"video-M7lc1UVf-VE","videoId":"M7lc1UVf-VE","title":"A lesson","channelId":"UC-example","channel":"Example",' ..
				'"thumbnail":"","category":"Education","publishedAt":"2026-12-01T00:00:00Z"}]}'})
		elseif input.kind == "watch-later" then
			remote["playlist-items"] = input.value and {{id = "item", playlistId = "later", videoId = input.id}} or {}
		elseif input.kind == "preferences" then remote.preferences = {input.value}
		elseif input.kind == "playlist" then
			if input.id then
				for _, item in ipairs(remote.playlists) do if item.id == input.id then item.name = input.value.name end end
			else table.insert(remote.playlists, {id = "created", name = input.value.name, kind = "playlist"}) end
		end
		done({status = "completed", responseBody = '{"ok":true}'})
	end},
}
function backend:start(done) done(self.account.user) end
local library = {load = function() return {} end, loadHistory = function() return {} end,
	save = function() return true end, saveHistory = function() return true end}
local app = Controller.new(api, backend, library)
app:createWindow()
local tab = app.tabs[1]
t.expect(app.features.ready, "the private feature tables load with the account")
t.assertEqual(#commands, 0, "launch does not fetch a discovery catalog or upload history")
tab.actions.forYou()
t.assertEqual(tab.featureState, "results")
t.assertEqual(tab.featureRows[1].reason, "From a subscribed channel")
t.expect(tab.results.refs.featureHeading ~= nil and tab.results.refs.featureVideos ~= nil, "discovery renders its heading and grid")
local function imageIn(view)
	if view.className == "LuaAsyncImageView" then return view end
	for _, child in ipairs(view.subviews) do local found = imageIn(child); if found then return found end end
end
local function overlayIn(view)
	if view.className == "LuaPushButton" then return view end
	for _, child in ipairs(view.subviews) do local found = overlayIn(child); if found then return found end end
end
for _, width in ipairs({620, 1000, 1500}) do
	tab.window.size = ns.Size(width, 800)
	native._appkitLayout(tab.window)
	local image = assert(imageIn(tab.results.refs.featureVideos))
	t.assertEqual(image.frame.size.height, math.ceil(image.frame.size.width / tonumber(app.resources.videoRatio)),
		"feature actions reserve footer space without collapsing or distorting thumbnails")
	t.expect(image.frame.size.height > 0)
	local overlay = assert(overlayIn(tab.results.refs.featureVideos))
	local buttonFrame, imageFrame = overlay.frameInWindow, image.frameInWindow
	t.expect(buttonFrame.origin.x >= imageFrame.origin.x and buttonFrame.origin.x + buttonFrame.size.width <= imageFrame.origin.x + imageFrame.size.width
		and buttonFrame.origin.y >= imageFrame.origin.y and buttonFrame.origin.y + buttonFrame.size.height <= imageFrame.origin.y + imageFrame.size.height,
		"dismiss action stays inside the thumbnail")
end
t.assertEqual(tab.navigation.selected, "forYou")
tab.actions.watchLater()
t.assertEqual(tab.featureRows[1].id, sample.id)
t.assertEqual(videoRequests[1][1], sample.id, "saved IDs are hydrated with current YouTube data")
app:play(sample, tab)
t.expect(tab.watching)
t.expect(tab.player.footer.refs.channelLink ~= nil, "the channel opens a native page")
t.assertEqual(commands[#commands].kind, "catalog", "opening a video does not upload history without consent")
tab.player.actions.openPlaylistPicker()
t.expect(tab.featureSheetRefs.playlistPicker ~= nil, "the playlist selector lives in a native sheet")
t.expect(tab.featureSheet.size.height < 180, "the playlist picker does not reserve unused vertical space")
tab.featureSheetActions.confirm()
t.assertEqual(commands[#commands].kind, "playlist-item")
t.assertEqual(commands[#commands].value.playlistId, "lessons", "the sheet saves into the chosen playlist")
tab.player.actions.watchLater()
t.assertEqual(commands[#commands].kind, "watch-later")
t.assertEqual(commands[#commands].value, false, "removing an existing Watch Later item sends false, not an object")
app:backFromVideo(tab)
t.assertEqual(tab.featurePage, "watchLater", "Back returns to the originating library page")
t.assertEqual(#tab.featureRows, 0, "the removed saved video disappears")
app.features:openPreferences(tab)
t.expect(tab.featureSheetRefs.historyOptIn ~= nil, "discovery preferences are presented as a sheet")
local beforeCancel = #commands
tab.featureSheetActions.historyPersonalization(true)
tab.featureSheetActions.cancel()
t.assertEqual(#commands, beforeCancel, "canceling preferences does not save the draft")
t.assertEqual(tab.featurePage, "watchLater", "preferences do not replace the media page")
app.features:write(tab, "preferences", nil, {historyEnabled = true, interests = {"Education"}})
app.features:saveHistory(sample, tab.window)
t.assertEqual(commands[#commands].kind, "history", "history uploads only after an explicit opt-in")
app.features:show(tab, "channel", sample.channelId)
t.assertEqual(tab.featureChannel.title, "Example Channel")
t.assertEqual(tab.featureRows[1].id, sample.id)
t.assertEqual(tab.navigation.selected, "channels")
tab.actions.playlists()
tab.results.actions.createPlaylist()
t.expect(tab.featureSheetRefs.nameField ~= nil, "playlist creation uses a native sheet")
t.expect(tab.featureSheet.size.height < 180, "a one-field playlist popup does not reserve unused vertical space")
tab.featureSheetActions.cancel()
app.features:show(tab, "playlist", "lessons")
t.expect(tab.results.refs.renamePlaylist ~= nil, "rename is an icon on the playlist page")
tab.results.actions.renamePlaylist()
t.expect(tab.featureSheetRefs.nameField ~= nil, "rename opens a native sheet")
t.expect(tab.featureSheet.size.height < 180, "rename remains a compact one-field popup")
tab.featureSheetActions.editName("Renamed")
tab.featureSheetActions.confirm()
t.assertEqual(commands[#commands].kind, "playlist")
t.assertEqual(commands[#commands].id, "lessons")
t.assertEqual(commands[#commands].value.name, "Renamed", "rename saves the popup draft")
for _, width in ipairs({620, 1000, 1500}) do
	tab.window.size = ns.Size(width, 800)
	tab.actions.playlists()
	native._appkitLayout(tab.window)
	local content, pane = tab.results.refs.featureStatus.frameInWindow, tab.results.refs.featureStatusPane.frameInWindow
	t.expect(math.abs((content.origin.x + content.size.width / 2) - (pane.origin.x + pane.size.width / 2)) <= 1,
		"the management prompt is horizontally centered in the visible pane")
	t.expect(math.abs((content.origin.y + content.size.height / 2) - (pane.origin.y + pane.size.height / 2)) <= 1,
		"the management prompt is vertically centered in the visible pane")
	tab.results.actions.manageLibrary()
	t.expect(tab.featureSheet ~= nil, "the centered button opens library management")
	tab.featureSheetActions.cancel()
	app.features:show(tab, "forYou")
	tab.featureState, tab.featureRows = "loading", {}
	app.features:render(tab)
	native._appkitLayout(tab.window)
	local status, statusPane = tab.results.refs.featureStatus.frameInWindow, tab.results.refs.featureStatusPane.frameInWindow
	t.expect(math.abs((status.origin.x + status.size.width / 2) - (statusPane.origin.x + statusPane.size.width / 2)) <= 1,
		"loading is horizontally centered")
	t.expect(math.abs((status.origin.y + status.size.height / 2) - (statusPane.origin.y + statusPane.size.height / 2)) <= 1,
		"loading is vertically centered")
end
app.features:write(tab, "playlist", nil, {name = "Tutorials"})
t.assertEqual(remote.playlists[#remote.playlists].name, "Tutorials")
tab.actions.channels()
tab.results.actions.manageLibrary()
local content = tab.featureSheetRefs.managementContent
content:layout(tonumber(app.resources.managementSheetWidth) - 2 * tonumber(app.resources.pagePadding))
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
tab.featureSheetActions.cancel()
app.features:show(tab, "groupFeed", "learning")
tab.results.actions.editGroup()
t.expect(tab.featureSheetRefs.nameField ~= nil, "group editing is presented as a sheet above its video grid")
beforeCancel = #commands
tab.featureSheetActions["membership-" .. sample.channelId](false)
tab.featureSheetActions.cancel()
t.assertEqual(#commands, beforeCancel, "canceling group editing preserves membership")
tab.results.actions.editGroup()
tab.featureSheetActions["membership-" .. sample.channelId](false)
tab.featureSheetActions.confirm()
t.assertEqual(commands[#commands].kind, "group")
t.assertEqual(#commands[#commands].value.channelIds, 0, "group toggles update membership")
tab.actions.searchPage()
t.expect(tab.featurePage == nil and tab.page.destination == "search", "ordinary Search replaces feature pages")
app:closeTab(tab)
os.exit(t.summary() and 0 or 1)
