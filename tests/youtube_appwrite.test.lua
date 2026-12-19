_G.__headless = true
local WebPage = require("ui.webpage")
local originalLoad = WebPage.loadURL
WebPage.loadURL = function() end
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
function account:register(email, _, profile, done)
	registrationCount = registrationCount + 1
	local agreement = profile.prefs.videoBrowserAgreement
	t.assertEqual(agreement.version, "2026-12-17", "registration records the revision displayed in the app")
	t.expect(agreement.acceptedAt:match("^%d%d%d%d%-%d%d%-%d%dT") ~= nil, "and when it was accepted")
	self.user = {id = self.user.id, email = email, name = profile.name, anonymous = false}; done(self.user)
end
function account:signOut(done) self.user = nil; done(true) end
function account:anonymous(done) self.user = {id = "guest", anonymous = true}; done(self.user) end
local backend = require("tests.support.youtube").new({account = account, tables = rows}).backend
function account:forget() self.user = nil end
local api = {
	popular = function(_, done) done({}) end,
	channels = function(_, _, done) done({}) end,
	videoDetails = function(_, _, done) done({}) end,
	comments = function(_, _, _, _, done) done({}) end,
	uploadPlaylists = function(_, _, done) done({}) end,
	withPlaybackDetails = function(_, videos, done) done(videos) end,
}
local library = {accepted = function(self, version) return self.agreement == version end,
	accept = function(self, version) self.agreement = version end,
	load = function() return {} end, loadHistory = function() return {} end,
	save = function() return true end, saveHistory = function() return true end}
local function shown(tab) return tab.page.request:data({}) end
local app = Controller.new(api, backend, library)
app:createWindow()
local tab = app.tabs[1]
t.expect(not backend.started and not tab.page and tab.sheets.refs.agree, "first use waits for consent")
native._invokeAction(tab.sheets.refs.agree)
t.expect(backend.started and tab.page and not tab.sheets.sheet, "agreement opens the browser")
t.assertEqual(library.agreement, app.resources.accountAgreementVersion)
tab.actions.account()
t.expect(tab.page.refs.deleteAccount ~= nil, "guests can delete their account")
local content = assert(tab.page.refs.accountPage)
t.expect(shown(tab).mode == "login" and not tab.window.attachedSheet and not app.settings,
	"account starts with an inline login page, not Settings or a sheet")
local emailField, passwordField = tab.page.refs.accountEmail, tab.page.refs.accountPassword
t.assertEqual(emailField.frame.size.height, emailField.fittingSize.height, "the email field uses its natural height")
t.assertEqual(passwordField.frame.size.height, passwordField.fittingSize.height, "the secure field uses its natural height")
t.assertEqual(emailField.frame.size.height, passwordField.frame.size.height, "both fields match")
t.assertEqual(emailField.bezelStyle, 1, "email uses the native rounded bezel")
t.assertEqual(passwordField.bezelStyle, 1, "secure fields use the same rounded bezel")
t.assertEqual(emailField.placeholder, "Email")
t.assertEqual(emailField.accessibilityLabel, "Email", "placeholder-only email still has an accessibility name")
t.assertEqual(passwordField.accessibilityLabel, "Password", "the field name remains available after typing")
native._invokeAction(tab.page.refs.submitAccount)
t.assertEqual(tab.page.refs.accountMessage.text, "Enter an email address.", "form validation stays inside the page")
tab.page.actions.setEmail("alice@example.com")
tab.page.actions.setPassword("never-carry-this")
tab.page.refs.accountPassword.text = "never-carry-this"
native._invokeAction(tab.page.refs.openRegistration)
t.expect(shown(tab).mode == "register" and tab.page.refs.accountPage == content and not tab.window.attachedSheet,
	"Create Account changes the form in the same page")
t.assertEqual(tab.page.refs.accountEmail.text, "alice@example.com", "registration keeps the email")
t.assertEqual(tab.page.refs.accountPassword.text, "", "registration never inherits the password")
t.expect(tab.page.refs.accountName ~= nil and not tab.page.refs.accountSettings, "registration asks for a display name, not settings")
tab.page.actions.setPassword("short")
native._invokeAction(tab.page.refs.submitAccount)
t.expect(tab.page.refs.accountMessage.text:find("display name", 1, true) ~= nil, "a display name is required")
tab.page.actions.setName("Alice")
native._invokeAction(tab.page.refs.submitAccount)
t.expect(tab.page.refs.accountMessage.text:find("8 characters", 1, true) ~= nil, "registration enforces the password length")
tab.actions.back()
t.expect(shown(tab).mode == "login" and tab.page.refs.accountPage == content,
	"toolbar Back goes to login without leaving Account")
t.assertEqual(tab.page.refs.accountPassword.text, "", "returning to login clears the password")
tab.page.actions.setPassword("password123")
t.expect(native._textFieldTestCommand(tab.page.refs.accountPassword, "submit"), "Return signs in")
t.assertEqual(shown(tab).mode, "profile", "successful sign-in displays the account profile")
t.assertEqual(account.user.email, "alice@example.com")
tab.actions.browse()
app:play({id = "M7lc1UVf-VE", title = "Video", channelId = "UC-example"}, tab)
local bar = tab.player.bar
t.assertEqual(bar.refs.watchChannel.accessibilityLabel, "Open Channel")
native._invokeAction(bar.refs.watchSubscribe)
t.assertEqual(bar.refs.watchSubscribe.accessibilityLabel, "Unsubscribe")
t.assertEqual(rows.subscriptions[1].channelId, "UC-example")
tab.player.actions.like()
t.assertEqual(rows["video-ratings"][1].rating, "like")
tab.player.actions.dislike()
t.assertEqual(rows["video-ratings"][1].rating, "dislike")
native._invokeAction(bar.refs.watchSubscribe)
t.assertEqual(#rows.subscriptions, 0)
tab.actions.account()
t.assertEqual(shown(tab).mode, "profile")
native._invokeAction(tab.page.refs.accountSettings)
t.expect(app.settings and app.settings.template.refs.historyOptIn, "Account opens Discovery Settings after login")
app.settings.window:close()
native._invokeAction(tab.page.refs.submitAccount)
t.expect(account.user.anonymous and shown(tab).mode == "login", "sign-out returns to inline sign-in")
native._invokeAction(tab.page.refs.openRegistration)
tab.page.actions.setName("Visitor")
tab.page.actions.setEmail("new@example.com")
tab.page.actions.setPassword("password123")
native._invokeAction(tab.page.refs.submitAccount)
t.expect(shown(tab).review and not shown(tab).accepted and tab.page.refs.accountAgreement, "Continue shows an unchecked agreement")
tab.page.actions.submit()
t.assertEqual(registrationCount, 0, "registration cannot run until accepted")
native._invokeAction(tab.page.refs.reviewAccountPolicy)
t.expect(app.accountPolicy ~= nil, "the terms and privacy notice opens from registration")
app.accountPolicy:close()
tab.page.actions.acceptAgreement(true)
native._invokeAction(tab.page.refs.submitAccount)
t.assertEqual(registrationCount, 1, "acceptance enables creation")
t.assertEqual(account.user.email, "new@example.com", "register submits credentials from its own form")
t.expect(shown(tab).mode == "profile" and tab.page.refs.profileName.text == "Visitor",
	"successful registration shows the display name")
t.assertEqual(tab.navigation.footer.refs.accountButton.accessibilityLabel, "Visitor", "the sidebar does not show the email")
tab.app.confirm = function() return false end
native._invokeAction(tab.page.refs.deleteAccount)
t.expect(account.user ~= nil, "cancelling keeps the account")
tab.app.confirm = function() return true end
native._invokeAction(tab.page.refs.deleteAccount)
t.expect(not account.user and not backend.accountBusy, "confirmed deletion forgets the session")
t.expect(not tab.page.refs.deleteAccount and tab.page.refs.retryAccount, "a deleted account leaves the browser disconnected")
tab.window:close()
WebPage.loadURL = originalLoad
os.exit(t.summary() and 0 or 1)
