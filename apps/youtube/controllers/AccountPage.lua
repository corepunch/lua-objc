local AccountPage = {}
AccountPage.__index = AccountPage

function AccountPage.new(account, online, tabs, changed, openSettings, openPolicy, agreementVersion)
	return setmetatable({account = account, online = online, tabs = tabs, changed = changed,
		openSettings = openSettings, openPolicy = openPolicy, agreementVersion = agreementVersion}, AccountPage)
end

function AccountPage:isVisible(tab)
	return tab.page.destination == "account" and not tab.watching and not tab.featurePage
end

function AccountPage:refresh(tab, focus)
	if not self:isVisible(tab) then return end
	tab.page.render()
	local firstField = tab.results.refs.accountName or tab.results.refs.accountEmail
	if focus and firstField then tab.window:focus(firstField) end
end

function AccountPage:refreshAll()
	for _, tab in ipairs(self.tabs) do self:refresh(tab) end
end

function AccountPage:switch(tab, mode)
	if self.busy or not self:isVisible(tab) then return end
	local refs = tab.results.refs
	if refs.accountPassword then
		tab.window:focus(refs.openRegistration or refs.backToLogin)
		refs.accountPassword.text = ""
	end
	tab.accountForm = {mode = mode, email = tab.accountForm.email, name = tab.accountForm.name, password = ""}
	self:refresh(tab, true)
end

function AccountPage:backFromRegistration(tab)
	local form = tab.accountForm
	if not form or self.busy or not self:isVisible(tab) then return end
	if form.review then
		form.review, form.accepted, form.password, form.message = nil, nil, "", nil
		self:refresh(tab, true)
	else self:switch(tab, "login") end
end

function AccountPage:data(tab)
	local user = self.account.user
	local signedIn = user and not user.anonymous
	local form = tab.accountForm
	if not form or signedIn and form.mode ~= "profile" or not signedIn and form.mode == "profile" then
		form = {mode = signedIn and "profile" or "login", email = "", name = "", password = ""}
		tab.accountForm = form
	end
	return {
		mode = form.mode, email = form.email, name = form.name, review = form.review == true, accepted = form.accepted == true,
		profileEmail = user and user.email or "", profileName = user and user.name or "",
		canRegister = user ~= nil and user.anonymous == true, busy = self.busy == true, message = form.message,
		actions = {
			setEmail = function(value) form.email = value end,
			setName = function(value) form.name = value end,
			setPassword = function(value) form.password = value end,
			createAccount = function() self:switch(tab, "register") end,
			backToLogin = function() self:backFromRegistration(tab) end,
			reviewPolicy = self.openPolicy,
			acceptAgreement = function(value)
				if self.busy or tab.accountForm ~= form or not form.review then return end
				form.accepted = value == true
				form.message = nil
				self:refresh(tab)
			end,
			openSettings = self.openSettings,
			submit = function() self:submit(tab, form) end,
			submitField = function(command)
				if command ~= "submit" then return false end
				self:submit(tab, form)
				return true
			end,
			retry = function() self:request(tab, form, function(done) self.online:start(done) end) end,
		},
	}
end

function AccountPage:submit(tab, form)
	if not self:isVisible(tab) or tab.accountForm ~= form or self.busy then return end
	if form.mode == "profile" then
		return self:request(tab, form, function(done)
			self.account:signOut(function(ok, err)
				if ok then self.account:anonymous(done) else done(nil, err) end
			end)
		end)
	end
	if form.mode == "register" and not (self.account.user and self.account.user.anonymous) then return end
	local email = form.email:match("^%s*(.-)%s*$")
	local password = form.password
	local name = form.name:match("^%s*(.-)%s*$")
	local nameLength = utf8.len(name)
	if form.mode == "register" and (not nameLength or nameLength < 1 or nameLength > 128) then
		form.message = "Enter a display name (up to 128 characters)."
	elseif not email:match("^[^@%s]+@[^@%s]+%.[^@%s]+$") then
		form.message = "Enter a valid email address."
	elseif form.mode == "register" and #password < 8 then
		form.message = "Use at least eight characters for your password."
	elseif password == "" then
		form.message = "Enter your password."
	elseif form.mode == "register" and not form.review then
		form.review, form.message = true, nil
	elseif form.mode == "register" and not form.accepted then
		form.message = "Agree to the Terms and Privacy Notice to continue."
	else
		return self:request(tab, form, function(done)
			if form.mode == "register" then self.account:registerProfile(name, email, password, self.agreementVersion, done)
			else self.account:signIn(email, password, done) end
		end)
	end
	self:refresh(tab)
end

function AccountPage:request(tab, form, send)
	if not self:isVisible(tab) or tab.accountForm ~= form or self.busy then return end
	self.busy, form.message, form.password = true, nil, ""
	local refs = tab.results.refs
	if refs.accountPassword then
		tab.window:focus(refs.submitAccount)
		refs.accountPassword.text = ""
		form.password = ""
	end
	self:refreshAll()
	send(function(user, err)
		self.busy = false
		if user or form.mode == "profile" and not self.account.user then
			self.changed()
			return
		elseif tab.accountForm == form then
			form.review, form.accepted = nil, nil
			form.message = (type(err) == "table" and err.message or type(err) == "string" and err)
				or "Couldn’t complete that request. Try again."
		end
		self:refreshAll()
	end)
end

return AccountPage
