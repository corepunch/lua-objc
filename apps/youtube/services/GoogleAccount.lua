local GoogleAccount = {}
GoogleAccount.__index = GoogleAccount
GoogleAccount.credentialEntry = "youtube.googleOAuthDesktopClient"
GoogleAccount.sessionEntry = "youtube.googleOAuthSession"
GoogleAccount.youtubeScope = "https://www.googleapis.com/auth/youtube.readonly"

local AUTHORIZE = "https://accounts.google.com/o/oauth2/v2/auth"
local TOKEN = "https://oauth2.googleapis.com/token"
local PROFILE = "https://openidconnect.googleapis.com/v1/userinfo"

local function form(fields)
	local function encode(value)
		return (value:gsub("([^A-Za-z0-9._~%-])", function(byte)
			return string.format("%%%02X", byte:byte())
		end))
	end
	local items = {}
	for key, value in pairs(fields) do
		table.insert(items, key .. "=" .. encode(value))
	end
	return table.concat(items, "&")
end

function GoogleAccount.new(platform, clientFile, channel)
	return setmetatable({platform = platform, clientFile = clientFile, channel = channel}, GoogleAccount)
end

function GoogleAccount:_client()
	local source
	if self.clientFile and self.clientFile ~= "" then
		local file = io.open(self.clientFile, "r")
		if not file then return nil, "The Google Desktop app client JSON could not be opened." end
		source = file:read("*a")
		file:close()
	elseif self.platform.Credentials then
		source = self.platform.Credentials.get(GoogleAccount.credentialEntry)
	end
	if not source or source == "" then
		return nil, "Set up a Google Desktop app OAuth client or set YOUTUBE_OAUTH_CLIENT_FILE to its client JSON."
	end
	local ok, config = pcall(self.platform.json_parse, source)
	local client = ok and type(config) == "table" and config.installed
	if type(client) ~= "table" or type(client.client_id) ~= "string" or client.client_id == ""
		or type(client.client_secret) ~= "string" or client.client_secret == "" then
		return nil, "Use a Google OAuth client JSON for the Desktop app application type."
	end
	return client
end

function GoogleAccount:_json(source)
	if type(source) ~= "string" then return nil end
	local ok, data = pcall(self.platform.json_parse, source)
	if ok and type(data) == "table" then return data end
end

function GoogleAccount:_token(client, fields, done)
	fields.client_id, fields.client_secret = client.client_id, client.client_secret
	return self.platform.http({
		url = TOKEN, method = "POST", timeout = 15,
		headers = {["Content-Type"] = "application/x-www-form-urlencoded"},
		body = form(fields),
	}, function(response)
		local data = response and self:_json(response.body)
		if response and response.status == 200 and data
			and type(data.access_token) == "string" and data.access_token ~= "" then
			done(data)
		else
			done(nil, data and data.error)
		end
	end)
end

function GoogleAccount:_profile(token, done)
	return self.platform.http({
		url = PROFILE, timeout = 15, headers = {Authorization = "Bearer " .. token},
	}, function(response)
		local profile = response and response.status == 200 and self:_json(response.body)
		if type(profile) ~= "table" or type(profile.sub) ~= "string" or profile.sub == "" then return done(nil) end
		done({
			name = type(profile.name) == "string" and profile.name ~= "" and profile.name or "Google account",
			picture = type(profile.picture) == "string" and profile.picture:match("^https://.+") or nil,
		})
	end)
end

function GoogleAccount:_save(client, authorization, profile)
	local encoded = self.platform._jsonEncode({
		client = client.client_id, refresh = authorization.refresh, scope = authorization.scope, profile = profile,
	})
	return self.platform.Credentials.set(self.sessionEntry, encoded)
end

local function hasYouTube(scope)
	for entry in (type(scope) == "string" and scope or ""):gmatch("%S+") do
		if entry == GoogleAccount.youtubeScope then return true end
	end
	return false
end

local function authorization(token, previous)
	previous = previous or {}
	return {
		scope = token.scope or previous.scope,
		refresh = token.refresh_token or previous.refresh,
		access = token.access_token,
		expires = os.time() + math.max(0, (tonumber(token.expires_in) or 3600) - 30),
	}
end

function GoogleAccount:hasYouTubeAccess()
	return self.authorization ~= nil and hasYouTube(self.authorization.scope)
end

function GoogleAccount:readYouTube(done)
	local current = self.authorization
	if not self:hasYouTubeAccess() then return done(nil, "Connect your YouTube account to load subscriptions.") end
	if current.access and current.expires > os.time() then return done(current.access) end
	local client = self:_client()
	if not client or not current.refresh then
		return done(nil, "Reconnect your YouTube account to load subscriptions.")
	end
	return self:_token(client, {grant_type = "refresh_token", refresh_token = current.refresh}, function(token, reason)
		if self.authorization ~= current then return end
		if reason == "invalid_grant" then self:signOut() end
		if not token then return done(nil, "Could not renew your YouTube session. Try again or reconnect your account.") end
		local renewed = authorization(token, current)
		self.authorization = renewed
		if self.profile then self:_save(client, renewed, self.profile) end
		if not self:hasYouTubeAccess() then return done(nil, "Reconnect your YouTube account to load subscriptions.") end
		done(renewed.access)
	end)
end

function GoogleAccount:_identity(access, scope, fallback, done)
	if self.channel and hasYouTube(scope) then
		local cancel, stopped
		cancel = self.channel(access, function(channel)
			if stopped then return end
			if channel then return done(channel) end
			if fallback and fallback.channel then return done(fallback) end
			cancel = self:_profile(access, done)
		end)
		return function()
			stopped = true
			if cancel then cancel() end
		end
	end
	return self:_profile(access, done)
end

function GoogleAccount:signOut()
	local ok, message = self.platform.Credentials.remove(self.sessionEntry)
	if ok then self.authorization, self.profile = nil, nil end
	return ok, message
end

function GoogleAccount:restore(done)
	local client = self:_client()
	if not client then return done(nil) end
	local session = self:_json(self.platform.Credentials.get(self.sessionEntry))
	if not session or session.client ~= client.client_id or type(session.refresh) ~= "string"
		or session.refresh == "" then return done(nil) end
	local cancel, stopped
	cancel = self:_token(client, {grant_type = "refresh_token", refresh_token = session.refresh}, function(token, reason)
		if stopped then return end
		if reason == "invalid_grant" then
			self:signOut()
			return done(nil)
		end
		local current = token and authorization(token, session) or {scope = session.scope, refresh = session.refresh}
		if not token then
			self.authorization, self.profile = current, session.profile
			return done(session.profile)
		end
		cancel = self:_identity(current.access, current.scope, session.profile, function(profile)
			if stopped then return end
			self.authorization, self.profile = current, profile or session.profile
			if self.profile then self:_save(client, current, self.profile) end
			done(self.profile)
		end)
	end)
	return function()
		stopped = true
		if cancel then cancel() end
	end
end

function GoogleAccount:signIn(done)
	local client, message = self:_client()
	if not client then return done(nil, message) end
	local cancel, stopped
	local authURL = AUTHORIZE .. "?" .. form({
		client_id = client.client_id, response_type = "code", scope = "openid profile " .. self.youtubeScope,
		prompt = "consent select_account", access_type = "offline",
	})
	local function authorized(code, verifier, redirect)
		if stopped then return end
		if not code then return done(nil, verifier) end
		cancel = self:_token(client, {
			code = code, code_verifier = verifier, redirect_uri = redirect,
			grant_type = "authorization_code",
		}, function(token)
			if stopped then return end
			if not token then
				return done(nil, "Google could not complete sign-in. Check the Desktop app OAuth client and try again.")
			end
			local current = authorization(token)
			cancel = self:_identity(current.access, current.scope, nil, function(profile)
				if stopped then return end
				if not profile then
					return done(nil, "Google could not load your profile. Please try again.")
				end
				self.authorization, self.profile = current, profile
				if type(current.refresh) ~= "string" or current.refresh == ""
					or not self:_save(client, current, profile) then
					return done(profile, "The session could not be saved to Keychain. Sign in again after closing the app.")
				end
				done(profile)
			end)
		end)
	end
	local ok, result = pcall(self.platform.authorizeBrowser, authURL, authorized)
	if not ok then return done(nil, "Unable to start Google sign-in.") end
	cancel = result
	return function()
		stopped = true
		if cancel then cancel() end
	end
end

return GoogleAccount
