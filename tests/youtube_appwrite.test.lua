_G.__headless = true
local t = require("TestKit")
local ns = require("AppKit")
local Controller = require("apps.youtube.Controller")
local YouTube = require("apps.youtube.services.YouTube")
t.assertEqual(YouTube.channelURL("UC-example"), "https://www.youtube.com/channel/UC-example")
t.expect(not pcall(YouTube.channelURL, "bad/channel"), "channel links reject invalid IDs")
local rows = {subscriptions = {}, ["video-ratings"] = {}}
local account = {user = {id = "alice", anonymous = true}}
function account:signIn(email, _, done)
	self.user = {id = "alice", email = email, anonymous = false}; done(self.user)
end
function account:register(email, password, done) self:signIn(email, password, done) end
function account:signOut(done) self.user = nil; done(true) end
function account:anonymous(done) self.user = {id = "guest", anonymous = true}; done(self.user) end
local backend = {account = account}
backend.rows = {list = function(_, tableName, _, done)
	local records = rows[tableName] or {}
	done(records, nil, #records)
end}
backend.client = {call = function(_, request, done)
	local operation = ns.json_parse(request.body.body)
	local tableName = operation.kind == "rating" and "video-ratings" or "subscriptions"
	local field = operation.kind == "rating" and "videoId" or "channelId"
	local tableRows = rows[tableName]
	for i = #tableRows, 1, -1 do if tableRows[i][field] == operation.id then table.remove(tableRows, i) end end
	if operation.value and operation.value ~= ns.null then
		local row = {id = "record", [field] = operation.id}
		if operation.kind == "rating" then row.rating = operation.value end
		table.insert(tableRows, row)
	end
	done({status = "completed", responseBody = '{"ok":true}'})
end}
function backend:start(done) done(self.account.user) end
local api = {
	popular = function(_, done) done({}) end,
	videoDetails = function(_, _, done) done({}) end,
	comments = function(_, _, _, _, done) done({}) end,
	uploadPlaylists = function(_, _, done) done({}) end,
	withPlaybackDetails = function(_, videos, done) done(videos) end,
}
local library = {load = function() return {} end, loadHistory = function() return {} end,
	save = function() return true end, saveHistory = function() return true end}
local app = Controller.new(api, backend, library)
app:createWindow()
local tab = app.tabs[1]
tab.actions.account()
t.expect(app.settings and app.settings.window.title == "Settings", "account opens in native Settings")
app.settings.actions.setEmail("alice@example.com")
app.settings.actions.setPassword("password123")
app.settings.actions.signIn()
app.settings.window:close()
t.assertEqual(account.user.email, "alice@example.com")
tab.actions.browse()
app:play({id = "M7lc1UVf-VE", title = "Video", channelId = "UC-example"}, tab)
local channelOpener
for _, item in ipairs(tab.window.toolbar.items) do
	if item.itemIdentifier == "watchLibrary" then channelOpener = item.subitems[1] end
end
t.expect(channelOpener and channelOpener.itemIdentifier == "watchChannel", "the channel has a native toolbar action")
tab.player.actions.subscribe()
t.assertEqual(rows.subscriptions[1].channelId, "UC-example")
tab.player.actions.like()
t.assertEqual(rows["video-ratings"][1].rating, "like")
tab.player.actions.dislike()
t.assertEqual(rows["video-ratings"][1].rating, "dislike")
tab.player.actions.subscribe()
t.assertEqual(#rows.subscriptions, 0)
tab.actions.account()
app.settings.actions.signOut()
t.expect(account.user.anonymous, "sign-out starts a new anonymous account")

app.settings.window:close()
tab.window:close()
os.exit(t.summary() and 0 or 1)
