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
	t.assertEqual(agreement.version, "2027-01-01", "registration records the revision displayed in the app")
	t.expect(agreement.acceptedAt:match("^%d%d%d%d%-%d%d%-%d%dT") ~= nil, "and when it was accepted")
	self.user = {id = self.user.id, email = email, name = profile.name, anonymous = false}; done(self.user)
end
function account:requestReset(email, done)
	self.recovery = {id = "reset" .. #email, email = email}; done(true)
end
function account:resetPassword(code, _, done)
	if code ~= "123456" then return done(nil, {message = "That code is incorrect or has expired."}) end
	local email = self.recovery.email
	self.recovery = nil
	self:signIn(email, nil, done)
end
function account:rename(name, done) self.user.name = name; done(self.user) end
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
t.expect(shown(tab).step == "welcome" and not tab.window.attachedSheet,
	"account starts with a welcome page, not Settings or a sheet")
t.expect(not tab.page.refs.accountEmail, "the welcome says what an account is for before asking for anything")
t.assertEqual(tab.page.refs.continueWithApple.title, "Continue with Apple")
native._invokeAction(tab.page.refs.continueWithApple)
t.expect(shown(tab).step == "apple" and not tab.page.refs.submitAccount.enabled, "Apple requires agreement")
tab.page.actions.acceptAgreement(true)
t.expect(tab.page.refs.submitAccount.enabled, "accepting enables Apple sign-in")
tab.actions.back()
native._invokeAction(tab.page.refs.openSignIn)
t.expect(tab.page.refs.continueWithApple ~= nil, "Apple sign-in is available")
t.assertEqual(shown(tab).step, "signin", "Sign In is a step of the page")
t.expect(not tab.page.refs.deleteAccount, "no step beside the welcome offers to delete the account")
t.expect(not tab.page.refs.accountDetail, "an empty guest library needs no warning")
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
t.expect(shown(tab).step == "register" and tab.page.refs.accountPage == content and not tab.window.attachedSheet,
	"Create Account changes the form in the same page")
t.expect(tab.page.refs.continueWithApple ~= nil, "Apple registration is available")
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
t.expect(shown(tab).step == "signin" and tab.page.refs.accountPage == content,
	"toolbar Back goes to sign-in without leaving Account")
t.assertEqual(tab.page.refs.accountPassword.text, "", "returning to login clears the password")
tab.page.actions.setPassword("password123")
t.expect(native._textFieldTestCommand(tab.page.refs.accountPassword, "submit"), "Return signs in")
t.assertEqual(shown(tab).step, "profile", "successful sign-in displays the account profile")
t.assertEqual(account.user.email, "alice@example.com")
t.assertEqual(tab.page.refs.linkApple.title, "Link Apple Account", "an unlinked account can link Apple")
tab.app.linkApple = function() account.user.appleLinked = true end
native._invokeAction(tab.page.refs.linkApple)
t.expect(account.user.appleLinked, "Link Apple Account starts the app link flow")
tab.actions.account()
t.assertEqual(tab.page.refs.linkApple.title, "Apple Linked", "linked Apple state appears on the profile")
t.expect(not tab.page.refs.linkApple.enabled, "a linked Apple account cannot be linked again")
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
t.assertEqual(shown(tab).step, "profile")
-- An account made without a name gets one here, and the sidebar shows it.
t.assertEqual(tab.navigation.footer.refs.accountButton.accessibilityLabel, "alice@example.com")
t.assertEqual(tab.page.refs.editName.title, "Add Your Name…")
native._invokeAction(tab.page.refs.editName)
tab.sheets.actions.editName("  Alice  ")
tab.sheets.actions.confirm()
t.assertEqual(account.user.name, "Alice")
t.assertEqual(tab.page.refs.accountTitle.text, "Alice", "the page is headed by the name")
t.assertEqual(tab.navigation.footer.refs.accountButton.accessibilityLabel, "Alice", "and so is the sidebar button")
native._invokeAction(tab.page.refs.submitAccount)
t.expect(account.user.anonymous and shown(tab).step == "welcome", "sign-out returns to the welcome")

-- A forgotten password: a code by email, then a new password.
rows.subscriptions = {{id = "guest-row", channelId = "UC-guest"}}
app:loadAccount()
native._invokeAction(tab.page.refs.openSignIn)
t.expect(tab.page.refs.accountDetail.text:find("guest", 1, true) ~= nil, "a guest with a library is told it stays behind")
tab.page.actions.setEmail("alice@example.com")
native._invokeAction(tab.page.refs.forgotPassword)
t.expect(shown(tab).step == "reset" and tab.page.refs.accountEmail.text == "alice@example.com", "the reset starts from the typed email")
tab.page.actions.setEmail("nobody")
native._textFieldTestCommand(tab.page.refs.accountEmail, "submit")
t.expect(shown(tab).step == "reset" and not account.recovery
	and tab.page.refs.accountMessage.text == "Enter an email address.", "Return with a malformed email says so and sends nothing")
tab.page.actions.setEmail("alice@example.com")
native._invokeAction(tab.page.refs.submitAccount)
t.expect(shown(tab).step == "code" and tab.page.refs.accountDetail.text:find("If alice@example.com has an account", 1, true) ~= nil,
	"the page does not reveal whether the account exists")
local firstRequest = account.recovery
native._invokeAction(tab.page.refs.resendCode)
t.expect(account.recovery ~= firstRequest and tab.page.refs.accountResent, "Send Again asks for another code and says so")
tab.page.actions.setCode("12345")
tab.page.actions.setPassword("password456")
native._invokeAction(tab.page.refs.submitAccount)
t.expect(tab.page.refs.accountMessage.text:find("6-digit", 1, true) ~= nil, "an incomplete code is refused before sending")
tab.page.actions.setCode("999999")
tab.page.refs.accountPassword.text = "password456"
native._invokeAction(tab.page.refs.submitAccount)
t.expect(shown(tab).step == "code" and account.user.anonymous, "a wrong code can be corrected")
t.assertEqual(tab.page.refs.accountCode.text, "999999", "the typed code stays")
t.assertEqual(tab.page.refs.accountPassword.text, "", "the sent password leaves its field")
tab.actions.back()
t.assertEqual(shown(tab).step, "reset", "Back returns to the email")
native._invokeAction(tab.page.refs.submitAccount)
tab.page.actions.setCode("123 456")
tab.page.actions.setPassword("password456")
native._invokeAction(tab.page.refs.submitAccount)
t.expect(shown(tab).step == "profile" and account.user.email == "alice@example.com", "the new password signs in at once")
rows.subscriptions = {}
native._invokeAction(tab.page.refs.submitAccount)
native._invokeAction(tab.page.refs.openRegistration)
tab.page.actions.setName("Visitor")
tab.page.actions.setEmail("new@example.com")
tab.page.actions.setPassword("password123")
native._invokeAction(tab.page.refs.submitAccount)
t.expect(shown(tab).step == "review" and not shown(tab).accepted and tab.page.refs.accountAgreement, "Continue shows an unchecked agreement")
tab.page.actions.submit()
t.assertEqual(registrationCount, 0, "registration cannot run until accepted")
native._invokeAction(tab.page.refs.reviewAccountPolicy)
t.expect(app.accountPolicy ~= nil, "the terms and privacy notice opens from registration")
app.accountPolicy:close()
tab.page.actions.acceptAgreement(true)
native._invokeAction(tab.page.refs.submitAccount)
t.assertEqual(registrationCount, 1, "acceptance enables creation")
t.assertEqual(account.user.email, "new@example.com", "register submits credentials from its own form")
t.expect(shown(tab).step == "profile" and tab.page.refs.accountTitle.text == "Visitor",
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
