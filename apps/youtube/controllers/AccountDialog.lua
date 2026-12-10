local ns = require("AppKit")
local xml = require("ui.xml")
local Template = require("ui.template")

local AccountDialog = {}
AccountDialog.__index = AccountDialog

local VIEWS = "apps/youtube/views/"
local titles = {login = "Sign In", register = "Create Account", profile = "Account"}

function AccountDialog.new(account, online, resources, changed)
	return setmetatable({account = account, online = online, resources = resources, changed = changed}, AccountDialog)
end

function AccountDialog:render(dialog)
	if self.current ~= dialog then return end
	local user = self.account.user
	local _, refs = dialog.template:update({
		mode = dialog.mode, title = titles[dialog.mode], email = dialog.email,
		profileEmail = user and user.email or "", canRegister = user ~= nil and user.anonymous == true,
		busy = self.busy == true, message = dialog.message, actions = dialog.actions,
	})
	dialog.refs = refs
	if dialog.sheet then dialog.sheet:sizeToFit(dialog.tab.window.size.height) end
end

function AccountDialog:close(dialog)
	if self.current ~= dialog then return end
	self.current, dialog.password = nil, ""
	ns.dismiss(dialog.sheet)
end

function AccountDialog:open(tab, mode, email)
	if self.busy then return end
	if self.current then self:close(self.current) end
	local user = self.account.user
	local dialog = {tab = tab, mode = mode or (user and not user.anonymous and "profile" or "login"),
		email = email or "", password = ""}
	self.current = dialog
	dialog.actions = {
		cancel = function()
			if not self.busy then self:close(dialog) end
		end,
		setEmail = function(value) dialog.email = value end,
		setPassword = function(value) dialog.password = value end,
		createAccount = function() self:open(tab, "register", dialog.email) end,
		backToLogin = function() self:open(tab, "login", dialog.email) end,
		submit = function() self:submit(dialog) end,
		retry = function() self:request(dialog, function(done) self.online:start(done) end, true) end,
	}
	dialog.sheet = ns.presentSheet(function()
		local sheet, refs = xml.renderFile(VIEWS .. "sheets/AccountDialog.etlua",
			{resources = self.resources}, ns)
		dialog.template = Template.new(refs.accountBody, VIEWS .. "components/AccountDialogBody.etlua", ns,
			function() return self.resources end)
		self:render(dialog)
		return sheet
	end, {parent = tab.window, presentationStyle = "formSheet"})
	return dialog
end

function AccountDialog:submit(dialog)
	if self.current ~= dialog or self.busy then return end
	if dialog.mode == "profile" then
		return self:request(dialog, function(done)
			self.account:signOut(function(ok, err)
				if ok then self.account:anonymous(done) else done(nil, err) end
			end)
		end)
	end
	local email = dialog.email:match("^%s*(.-)%s*$")
	local password = dialog.password
	if not email:match("^[^@%s]+@[^@%s]+%.[^@%s]+$") then
		dialog.message = "Enter a valid email address."
	elseif dialog.mode == "register" and #password < 8 then
		dialog.message = "Use at least eight characters for your password."
	elseif password == "" then
		dialog.message = "Enter your password."
	else
		local method = dialog.mode == "register" and "register" or "signIn"
		return self:request(dialog, function(done) self.account[method](self.account, email, password, done) end)
	end
	self:render(dialog)
end

function AccountDialog:request(dialog, send, keepOpen)
	if self.current ~= dialog or self.busy then return end
	self.busy, dialog.message, dialog.password = true, nil, ""
	-- Never put the password into template state. End field editing before
	-- clearing the native secure control so the field editor can't restore it.
	if dialog.refs.accountPassword then
		dialog.sheet:focus(dialog.refs.cancelAccount)
		dialog.refs.accountPassword.text = ""
		dialog.password = ""
	end
	self:render(dialog)
	send(function(user, err)
		self.busy = false
		if user or dialog.mode == "profile" and not self.account.user then
			if self.current == dialog and not keepOpen then self:close(dialog) end
			self.changed()
		end
		if self.current ~= dialog then return end
		if not user then
			dialog.message = (type(err) == "table" and err.message or type(err) == "string" and err)
				or "Couldn’t complete that request. Try again."
		end
		self:render(dialog)
	end)
end

return AccountDialog
