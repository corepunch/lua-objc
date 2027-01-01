local Routes = require("data.routes")
local Model = require("data.model")
local Accounts = require("data.account")
local Subscriptions = require("apps.youtube.models.Subscriptions")
local Playlists = require("apps.youtube.models.Playlists")
local Library = require("apps.youtube.pages.account.Library")

-- The account page. Signed in, it is the person's library (Library.lua) with
-- the account's own actions. Before that, a welcome that says what an account is for, then one
-- short form at a time. Signing in, registering, resetting a password and
-- signing out are the framework's (lua/data/account.lua); Video Browser adds
-- what it asks at sign-up: a display name, and the Terms and Privacy Notice
-- to accept. Each step is a location, so Back returns to the one before:
--
--   /account                              the welcome, or the signed-in profile
--   /account?mode=signin                  sign in
--   /account?mode=register                the sign-up form
--   /account?mode=register&step=review    the agreement
--   /account?mode=reset                   ask for a code by email
--   /account?mode=reset&step=code         the code and the new password
local Base = Accounts.route({view = "pages/account/Account"})

local Account = Routes.extend(Base, {
	queries = setmetatable({setName = true, reviewPolicy = true, openSettings = true}, {__index = Base.queries}),
})

local LOCATIONS = {
	signin = {mode = "signin"}, register = {mode = "register"}, review = {mode = "register", step = "review"},
	reset = {mode = "reset"}, code = {mode = "reset", step = "code"},
}
-- The field each step starts in.
local FIRST_FIELD = {signin = "accountEmail", register = "accountName", reset = "accountEmail", code = "accountCode"}

local function registered()
	local user = Model.backend.account.user
	return user ~= nil and not user.anonymous
end

function Account:init()
	self.step, self.attempt = "welcome", 0
	self.library = Library.new(self.app)
end

-- The password and code typed so far are dropped; a new `attempt` makes the
-- view build its fields again, empty.
function Account:forget()
	self.password, self.code, self.attempt = nil, nil, self.attempt + 1
end

function Account:start(step)
	self:forget()
	self.step, self.refocus, self.accepted, self.resent = step, true, nil, nil
	self.answered = Model.backend.account.recovery
end

function Account:focus(params, restoring)
	if not restoring then self.library:forget() end
	local step = "welcome"
	for name, location in pairs(LOCATIONS) do
		if location.mode == params.mode and location.step == params.step then step = name end
	end
	-- The agreement is reached with a password typed, and the code with one
	-- asked for; otherwise their flow starts again.
	if step == "review" then
		if self.password then self.step, self.accepted = step, nil; return end
		step = "register"
	end
	if step == "code" and not Model.backend.account.recovery then step = "reset" end
	self:start(step)
end

function Account:location()
	return not registered() and LOCATIONS[self.step] or {}
end

-- Where an answered request leaves the page.
function Account:advance(busy, failed)
	if busy then return end
	local recovery = Model.backend.account.recovery
	if registered() then
		self.step = "welcome"
	elseif self.step == "review" and not self.password then
		-- A registration the server refused goes back to the form: its
		-- password left the page when it was sent.
		self.step, self.accepted = "register", nil
	elseif self.step == "reset" and recovery and recovery ~= self.answered then
		self:start("code")
	elseif self.step == "code" and not recovery then
		-- The password was changed, but signing in with it failed.
		self:start("signin")
	elseif self.step == "code" and recovery ~= self.answered then
		self.answered, self.resent = recovery, not failed
	end
end

function Account:data(state)
	local data = Base.data(self, state)
	self:advance(data.busy, data.failure ~= nil)
	local user = Model.backend.account.user
	data.step = registered() and "profile" or self.step
	data.accepted, data.resent = self.accepted == true, self.resent == true
	data.name, data.profileName = self.name or "", user and user.name or ""
	data.recoveryEmail = Model.backend.account.recovery and Model.backend.account.recovery.email or ""
	data.attempt, data.code = self.attempt, self.code or ""
	data.guestLibrary = data.anonymous and (#Subscriptions:all() > 0 or #Playlists:all() > 0)
	if data.step == "profile" then
		data.library = self.library:data()
		data.handlers = data.library.handlers
	end
	if self.refocus then data.focus = FIRST_FIELD[data.step] end
	self.refocus = nil
	return data
end

function Account:setName(name) self.name = name end

function Account:openSignIn() self:start("signin") end
function Account:createAccount() self:start("register") end
function Account:forgotPassword() self:start("reset") end

function Account:resendCode()
	self.resent, self.email = nil, Model.backend.account.recovery.email
	Base.requestReset(self)
end

function Account:acceptAgreement(accepted)
	self.accepted = accepted == true
end

function Account:deleteAccount()
	local user = Model.backend.account.user
	if not user or Model.backend.accountBusy then return end
	local title = user.anonymous and "Delete Guest Account" or "Delete Account"
	if self.app.confirm({title = title .. "?", confirm = title,
		message = "This permanently deletes your Video Browser account and all synced data. Your bookmarks and local history stay on this Mac. This cannot be undone."}) then
		self:start("welcome")
		self.email, self.name = nil, nil
		self.app.deleteAccount()
	end
end

function Account:reviewPolicy() self.app.openPolicy() end
function Account:openSettings() self.app.openSettings() end
function Account:browse() self.app.show("home") end
function Account:retry()
	self.library:forget()
	self.app.reloadAccount()
end
-- Requests cut short by leaving the page are made again on return.
function Account:deactivate() self.library:forget(true) end

-- What is saved on the account before it is registered.
function Account:profile()
	return {name = self.name:match("^%s*(.-)%s*$"), prefs = {videoBrowserAgreement = {
		version = self.app.agreementVersion, acceptedAt = os.date("!%Y-%m-%dT%H:%M:%SZ"),
	}}}
end

local SUBMIT = {
	signin = function(self)
		Base.signIn(self)
		self:forget()
	end,
	register = function(self)
		local length = utf8.len((self.name or ""):match("^%s*(.-)%s*$"))
		Routes.assert(length and length >= 1 and length <= 128, "Enter a display name (up to 128 characters).")
		Accounts.check(self)
		self.step, self.accepted = "review", nil
	end,
	review = function(self)
		Routes.assert(self.accepted, "Agree to the Terms and Privacy Notice to continue.")
		Base.register(self)
	end,
	reset = function(self)
		self.answered = Model.backend.account.recovery
		Base.requestReset(self)
	end,
	code = function(self)
		self.resent = nil
		Base.resetPassword(self)
		-- The password was sent: its field empties, and the code stays to correct.
		self.attempt = self.attempt + 1
	end,
}

-- The step's one confirming button, and Return in its fields.
function Account:submit()
	if registered() then return Base.signOut(self) end
	local run = SUBMIT[self.step]
	if run and not Model.backend.accountBusy then run(self) end
end

function Account:submitField(command)
	if command ~= "submit" then return false end
	self:submit()
	return true
end

return {account = Account}
