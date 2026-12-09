local Account = {}
Account.__index = Account

function Account.new(platform, service, currentWindow, changed)
	return setmetatable({
		platform = platform, service = service, currentWindow = currentWindow, changed = changed,
	}, Account)
end

function Account:cancel()
	local attempt = self.attempt
	if not attempt then return end
	self.attempt = nil
	if attempt.cancel then attempt.cancel() end
	attempt.scope:dispose()
end

function Account:show(window)
	if self.profile then
		local connect = self.service.hasYouTubeAccess and not self:hasYouTubeAccess()
		local message = self.profile.channel and "Connected to your YouTube channel." or "Signed in with Google."
		local response = self.platform.Alert({title = self.profile.name, message = message,
			buttons = connect and {"Connect YouTube", "Sign out", "Done"} or {"Sign out", "Done"}, parent = window})
		if connect and response == 1 then return self:connect(window) end
		if response ~= (connect and 2 or 1) then return end
		if self.service.signOut and not self.service:signOut() then
			self.platform.Alert({title = "Google sign-out",
				message = "The saved session could not be removed from Keychain.", parent = window})
			return
		end
		self.profile = nil
		self.changed()
		return
	end
	self:connect(window)
end

function Account:hasYouTubeAccess()
	return self.service.hasYouTubeAccess and self.service:hasYouTubeAccess() or false
end

function Account:connect(window)
	if self.attempt then
		local title = self.attempt.restoring and "Restoring your Google session" or "Finish signing in in your browser"
		local response = self.platform.Alert({title = title,
			buttons = {"Keep waiting", "Cancel sign-in"}, parent = window})
		if response == 2 then self:cancel() end
		return
	end
	self:start(false)
end

function Account:restore()
	if self.service.restore then self:start(true) end
end

function Account:start(restoring)
	local attempt = {scope = self.platform.Scope.new(), restoring = restoring}
	self.attempt = attempt
	attempt.cancel = self.platform.Scope.withScope(attempt.scope, function()
		local request = restoring and self.service.restore or self.service.signIn
		return request(self.service, function(profile, message)
			if self.attempt ~= attempt then return end
			self.attempt = nil
			attempt.scope:dispose()
			if profile then
				self.profile = profile
				self.changed()
			end
			local active = self.currentWindow()
			if active and message then
				self.platform.Alert({title = "Google sign-in", message = message, parent = active})
			end
		end)
	end)
end

return Account
