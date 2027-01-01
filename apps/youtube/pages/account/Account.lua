local Routes = require("data.routes")
local Model = require("data.model")
local Accounts = require("data.account")

-- The account page. Signing in, registering and signing out are the
-- framework's (lua/data/account.lua); Video Browser adds what it asks at
-- sign-up: a display name, and the Terms and Privacy Notice to accept on a
-- second step. Each step is a location, so Back returns to the one before:
--
--   /account                              sign in, or the signed-in profile
--   /account?mode=register                the sign-up form
--   /account?mode=register&step=review    the agreement
local Base = Accounts.route({view = "pages/account/Account"})

local Account = Routes.extend(Base, {
	queries = {setEmail = true, setPassword = true, setName = true, reviewPolicy = true, openSettings = true},
})

function Account:init()
	self.attempt = 0
end

-- The password typed so far is dropped; a new `attempt` makes the view build
-- its fields again, empty.
function Account:forget()
	self.password, self.attempt = nil, self.attempt + 1
end

function Account:focus(params)
	local registering = params.mode == "register"
	local review = registering and params.step == "review"
	-- The agreement is reached with a password typed; arriving at any other
	-- step starts the fields again.
	if not (review and self.password) then
		review = false
		self:forget()
	end
	self.registering, self.review, self.accepted = registering, review, nil
	self.refocus = true
end

function Account:location()
	local user = Model.backend.account.user
	if user and not user.anonymous then return {} end
	return {mode = self.registering and "register" or nil, step = self.review and "review" or nil}
end

function Account:data(state)
	local data = Base.data(self, state)
	local user = Model.backend.account.user
	-- A registration the server refused goes back to the form: its password
	-- left the page when it was sent.
	if self.review and not self.password and not data.busy then self.review, self.accepted = false, nil end
	data.mode = not data.anonymous and "profile" or self.registering and "register" or "login"
	data.review, data.accepted = self.review == true, self.accepted == true
	data.name, data.profileName = self.name or "", user and user.name or ""
	data.canRegister, data.attempt = user ~= nil and user.anonymous == true, self.attempt
	if self.refocus and data.mode ~= "profile" and not data.review then
		data.focus = data.mode == "register" and "accountName" or "accountEmail"
	end
	self.refocus = nil
	return data
end

function Account:setName(name) self.name = name end

function Account:createAccount()
	self.registering, self.review, self.accepted, self.refocus = true, false, nil, true
	self:forget()
end

function Account:backToLogin()
	self.app.back()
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
		self:forget()
		self.email, self.name = nil, nil
		self.app.deleteAccount()
	end
end

function Account:reviewPolicy() self.app.openPolicy() end
function Account:openSettings() self.app.openSettings() end
function Account:browse() self.app.show("home") end
function Account:retry() self.app.reloadAccount() end

-- What is saved on the account before it is registered.
function Account:profile()
	return {name = self.name:match("^%s*(.-)%s*$"), prefs = {videoBrowserAgreement = {
		version = self.app.agreementVersion, acceptedAt = os.date("!%Y-%m-%dT%H:%M:%SZ"),
	}}}
end

-- The page's one confirming button, and Return in the password field.
function Account:submit()
	local user = Model.backend.account.user
	if user and not user.anonymous then return Base.signOut(self) end
	if not self.registering then
		Base.signIn(self)
		return self:forget()
	end
	if not self.review then
		local length = utf8.len((self.name or ""):match("^%s*(.-)%s*$"))
		Routes.assert(length and length >= 1 and length <= 128, "Enter a display name (up to 128 characters).")
		Accounts.check(self)
		self.review, self.accepted = true, nil
		return
	end
	Routes.assert(self.accepted, "Agree to the Terms and Privacy Notice to continue.")
	Base.register(self)
end

function Account:submitField(command)
	if command ~= "submit" then return false end
	self:submit()
	return true
end

return {account = Account}
