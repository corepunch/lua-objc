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
local registrationCount = 0
function account:registerProfile(name, email, _, agreementVersion, done)
	registrationCount = registrationCount + 1
	t.assertEqual(agreementVersion, "2026-12-10", "registration records the revision displayed in the app")
	self.user = {id = self.user.id, email = email, name = name, anonymous = false}; done(self.user)
end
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
	channels = function(_, _, done) done({}) end,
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
local content = assert(tab.results.refs.accountPage)
t.expect(tab.accountForm.mode == "login" and not tab.window.attachedSheet and not app.settings,
	"account starts with an inline login page, not Settings or a sheet")
local emailField, passwordField = tab.results.refs.accountEmail, tab.results.refs.accountPassword
t.assertEqual(emailField.frame.size.height, emailField.fittingSize.height, "the email field uses its natural height")
t.assertEqual(passwordField.frame.size.height, passwordField.fittingSize.height, "the secure field uses its natural height")
t.assertEqual(emailField.frame.size.height, passwordField.frame.size.height, "both fields match")
t.assertEqual(emailField.bezelStyle, 1, "email uses the native rounded bezel")
t.assertEqual(passwordField.bezelStyle, 1, "secure fields use the same rounded bezel")
t.assertEqual(emailField.placeholder, "Email")
t.assertEqual(emailField.accessibilityLabel, "Email", "placeholder-only email still has an accessibility name")
t.assertEqual(passwordField.accessibilityLabel, "Password", "the field name remains available after typing")
native._invokeAction(tab.results.refs.submitAccount)
t.assertEqual(tab.results.refs.accountMessage.text, "Enter a valid email address.", "form validation stays inside the page")
tab.results.actions.setEmail("alice@example.com")
tab.results.actions.setPassword("never-carry-this")
tab.results.refs.accountPassword.text = "never-carry-this"
native._invokeAction(tab.results.refs.openRegistration)
t.expect(tab.accountForm.mode == "register" and tab.results.refs.accountPage == content and not tab.window.attachedSheet,
	"Create Account changes the form in the same page")
t.assertEqual(tab.results.refs.accountEmail.text, "alice@example.com", "registration keeps the email")
t.assertEqual(tab.results.refs.accountPassword.text, "", "registration never inherits the password")
t.expect(tab.results.refs.accountName ~= nil and not tab.results.refs.accountSettings, "registration asks for a display name, not settings")
tab.results.actions.setPassword("short")
native._invokeAction(tab.results.refs.submitAccount)
t.expect(tab.results.refs.accountMessage.text:find("display name", 1, true) ~= nil, "a display name is required")
tab.results.actions.setName("Alice")
native._invokeAction(tab.results.refs.submitAccount)
t.expect(tab.results.refs.accountMessage.text:find("eight characters", 1, true) ~= nil, "registration enforces the password length")
tab.actions.back()
t.expect(tab.accountForm.mode == "login" and tab.results.refs.accountPage == content,
	"toolbar Back goes to login without leaving Account")
t.assertEqual(tab.results.refs.accountPassword.text, "", "returning to login clears the password")
tab.results.actions.setPassword("password123")
t.expect(native._textFieldTestCommand(tab.results.refs.accountPassword, "submit"), "Return signs in")
t.assertEqual(tab.accountForm.mode, "profile", "successful sign-in displays the account profile")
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
t.assertEqual(tab.accountForm.mode, "profile")
native._invokeAction(tab.results.refs.accountSettings)
t.expect(app.settings and app.settings.template.refs.historyOptIn, "Account opens Discovery Settings after login")
app.settings.window:close()
native._invokeAction(tab.results.refs.submitAccount)
t.expect(account.user.anonymous and tab.accountForm.mode == "login", "sign-out returns to inline sign-in")
native._invokeAction(tab.results.refs.openRegistration)
tab.results.actions.setName("Visitor")
tab.results.actions.setEmail("new@example.com")
tab.results.actions.setPassword("password123")
native._invokeAction(tab.results.refs.submitAccount)
t.expect(tab.accountForm.review and not tab.accountForm.accepted and tab.results.refs.accountAgreement, "Continue shows an unchecked agreement")
tab.results.actions.submit()
t.assertEqual(registrationCount, 0, "registration cannot run until accepted")
native._invokeAction(tab.results.refs.reviewAccountPolicy)
t.expect(app.accountPolicy ~= nil, "the terms and privacy notice opens from registration")
app.accountPolicy:close()
tab.results.actions.acceptAgreement(true)
native._invokeAction(tab.results.refs.submitAccount)
t.assertEqual(registrationCount, 1, "acceptance enables creation")
t.assertEqual(account.user.email, "new@example.com", "register submits credentials from its own form")
t.expect(tab.accountForm.mode == "profile" and tab.results.refs.profileName.text == "Visitor",
	"successful registration shows the display name")
t.assertEqual(tab.navigation.footer.refs.accountButton.accessibilityLabel, "Visitor", "the sidebar does not show the email")
tab.window:close()
os.exit(t.summary() and 0 or 1)
