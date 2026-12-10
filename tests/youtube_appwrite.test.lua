_G.__headless = true
local t = require("TestKit")
local ns = require("AppKit")
local native = require("AppKitNative")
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
local login = assert(app.accountDialog.current)
t.expect(login.mode == "login" and not app.settings, "account starts with a login sheet, not Settings")
local emailField, passwordField = login.refs.accountEmail, login.refs.accountPassword
t.assertSize(emailField, 400, emailField.fittingSize.height, "the email field uses its natural height")
t.assertSize(passwordField, 400, passwordField.fittingSize.height, "the secure field uses its natural height")
t.assertEqual(emailField.frame.size.height, passwordField.frame.size.height, "both fields match")
login.actions.submit()
t.assertEqual(login.refs.accountMessage.text, "Enter a valid email address.", "form validation stays inside the dialog")
login.actions.setEmail("alice@example.com")
login.actions.setPassword("never-carry-this")
native._invokeAction(login.refs.openRegistration)
local register = assert(app.accountDialog.current)
t.expect(register.mode == "register" and register.sheet ~= login.sheet, "Create Account opens a separate native sheet")
t.assertEqual(register.refs.accountEmail.text, "alice@example.com", "the new sheet keeps the email")
t.assertEqual(register.refs.accountPassword.text, "", "the new sheet never inherits the password")
register.actions.setPassword("short")
register.actions.submit()
t.expect(register.refs.accountMessage ~= nil, "registration enforces the password length")
native._invokeAction(register.refs.backToLogin)
login = assert(app.accountDialog.current)
t.expect(login.mode == "login" and login.sheet ~= register.sheet, "Back to Sign In opens login again")
t.assertEqual(login.refs.accountPassword.text, "", "returning to login clears the password")
login.actions.setPassword("password123")
native._invokeAction(login.refs.submitAccount)
t.expect(not app.accountDialog.current, "successful sign-in closes the sheet")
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
t.assertEqual(app.accountDialog.current.mode, "profile")
app.accountDialog.current.actions.submit()
t.expect(account.user.anonymous, "sign-out starts a new anonymous account")

tab.actions.account()
local newLogin = assert(app.accountDialog.current)
native._invokeAction(newLogin.refs.openRegistration)
local newRegister = assert(app.accountDialog.current)
newRegister.actions.setEmail("new@example.com")
newRegister.actions.setPassword("password123")
native._invokeAction(newRegister.refs.submitAccount)
t.assertEqual(account.user.email, "new@example.com", "register submits credentials from its own sheet")
t.expect(not app.accountDialog.current, "successful registration closes its sheet")
tab.window:close()
os.exit(t.summary() and 0 or 1)
