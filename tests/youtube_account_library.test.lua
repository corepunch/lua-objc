_G.__headless = true

-- The signed-in account page is the person's library: what synced, then a
-- shelf of new uploads, channels, Watch Later, playlists and local history.
local WebPage = require("ui.webpage")
WebPage.loadURL = function() end
local t = require("TestKit")
local native = require("AppKitNative")
local Controller = require("apps.youtube.Controller")
local Fake = require("tests.support.youtube")

local function video(id, title) return {id = id, title = title, channel = "Channel", channelId = "UC-1", publishedAt = "2026"} end

local waiting, calls, failure = {}, {}, nil
local function later(name, done, rows)
	calls[name] = (calls[name] or 0) + 1
	local request = {name = name}
	request.answer = function() if not request.cancelled then done(rows, nil) end end
	table.insert(waiting, request)
	return function() request.cancelled = true end
end
local function answer()
	local ready = waiting
	waiting = {}
	for _, request in ipairs(ready) do request.answer() end
end
local api = {
	popular = function(_, done) done({}) end,
	channels = function(_, ids, done)
		if failure then return done(nil, failure) end
		local rows = {}
		for index = #ids, 1, -1 do table.insert(rows, {id = ids[index], title = "Name of " .. ids[index]}) end
		return later("channels", done, rows)
	end,
	videos = function(_, ids, done)
		local rows = {}
		for index = #ids, 1, -1 do table.insert(rows, video(ids[index], "Saved " .. ids[index])) end
		return later("videos", done, rows)
	end,
	uploadPlaylists = function(_, _, done) return later("uploads", done, {"UU-1"}) end,
	uploads = function(_, _, done) done({video("new00000001", "Fresh upload")}) end,
	withPlaybackDetails = function(_, rows, done) done(rows) end,
	videoDetails = function(_, _, done) done({}) end,
	comments = function(_, _, _, _, done) done({}) end,
}
local history = {}
local library = {accepted = function() return true end, accept = function() end, load = function() return {} end,
	loadHistory = function() return history end, save = function() return true end, saveHistory = function() return true end}
local account = {user = {id = "u", email = "me@example.com", name = "", anonymous = false}}
function account:signOut(done) self.user = nil; done(true) end
function account:anonymous(done) self.user = {id = "guest", anonymous = true}; done(self.user) end
local fake = Fake.new({account = account, tables = {
	subscriptions = {{id = "s1", channelId = "UC-1", createdAt = "1"}, {id = "s2", channelId = "UC-2", createdAt = "2"}},
	playlists = {{id = "p1", name = "Lectures", createdAt = "1"}},
	["playlist-items"] = {
		{id = "i1", playlistId = "watch-later", videoId = "old00000001", createdAt = "1"},
		{id = "i2", playlistId = "watch-later", videoId = "new00000002", createdAt = "2"},
		{id = "i3", playlistId = "p1", videoId = "old00000001", createdAt = "3"},
	},
}})
local app = Controller.new(api, fake.backend, library)
app:createWindow()
local tab = app.tabs[1]

local function section(slug)
	for _, item in ipairs(tab.page.request:data({}).library.sections) do
		if item.slug == slug then return item end
	end
end

tab.actions.account()
local refs = function() return tab.page.refs end
t.assertEqual(refs().accountTitle.text, "me@example.com", "an account without a name goes by its email")
t.assertEqual(tab.navigation.footer.refs.accountButton.accessibilityLabel, "me@example.com", "also in the sidebar")
t.assertEqual(refs().accountSummary.text, "Synced: 2 channels · 1 playlist · 2 videos in Watch Later", "the page says what synced")
t.expect(section("subscriptions").loading and section("channels").loading and section("watchLater").loading, "shelves load on their own")
t.assertEqual(section("playlists").rows[1].detail, "1 video", "playlists need nothing from YouTube")
t.expect(not section("history"), "a shelf with nothing in it is left out")
t.expect(refs().deleteAccount and refs().submitAccount and refs().accountSettings, "the account's own actions stay")

answer()
t.assertEqual(section("subscriptions").rows[1].title, "Fresh upload", "new uploads arrive")
t.assertEqual(section("channels").rows[1].id, "UC-2", "the channel followed last is first")
t.assertEqual(section("watchLater").rows[1].id, "new00000002", "the video saved last is first")
local asked = calls.videos
tab:refresh()
t.assertEqual(calls.videos, asked, "drawing again asks nothing")

tab:perform("channel-UC-2")
t.expect(tab.destination == "channel" and tab.page.request.args.channel == "UC-2", "a channel opens its page")
tab.actions.back()
t.expect(tab.destination == "account" and calls.videos == asked and section("channels").rows[1], "Back shows the same answers")
tab:perform("category-watchLater")
t.assertEqual(tab.destination, "watchLater", "a heading opens the whole list")
waiting = {}

-- Left before YouTube answers: cancelled, and asked again on return.
tab.actions.account()
local before = calls.videos
tab:show("home")
t.expect(#waiting > 0 and waiting[1].cancelled, "leaving cancels what is still out")
waiting = {}
tab.actions.back()
t.assertEqual(calls.videos, before + 1, "returning asks again")
answer()

failure = "No connection"
tab.actions.account()
t.assertEqual(section("channels").message, "No connection", "a shelf that failed says so")
t.expect(section("playlists") and refs().accountSummary, "and the rest of the page stays")
failure = nil

-- Nothing saved yet.
fake.tables.subscriptions, fake.tables.playlists, fake.tables["playlist-items"] = {}, {}, {}
app:loadAccount()
t.expect(refs().emptyLibrary and not refs().accountSummary, "an empty library says how to fill it")
native._invokeAction(refs().browseVideos)
t.assertEqual(tab.destination, "home", "and leads to videos")

tab.actions.account()
native._invokeAction(refs().submitAccount)
t.expect(refs().openSignIn and not refs().accountProfile, "signing out returns to the welcome")
os.exit(t.summary() and 0 or 1)
