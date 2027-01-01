-- The person using the app: an Appwrite Account and its session.
--
--   local account = Account.new(client, {read = …, write = …, remove = …})
--   account:start(function(user, err) end)        -- at launch
--   account:register(email, password, profile, done) -- keeps an anonymous account's rows
--   account:rename(name, done)
--   account:signIn(email, password, done)
--   account:signOut(done)
--   account:requestReset(email, done)             -- emails a code
--   account:resetPassword(code, password, done)   -- and signs in with the new one
--
-- Every app starts with an anonymous session (docs/backend.md), so rows save
-- before anyone signs up. `register` turns that same account into an email
-- account; `signIn` moves to another existing account, leaving the anonymous
-- one's rows behind with it. `account.user` is `{id, email, name, anonymous}`
-- once a session is known, nil before.
--
-- The session credential is the one secret: it lives only in `secrets`, the
-- Keychain (`ns.Credentials`) in an app, and in `client.credential` while
-- the app runs; never in the store. The HTTP layer keeps no cookies, so the
-- credential is exactly what this module sends.
local Json = require("data.appwrite.json")
local Client = require("data.appwrite.client")

local Account = {}
Account.__index = Account

function Account.new(client, secrets)
	assert(getmetatable(client) == Client, "Account.new needs an Appwrite client")
	assert(type(secrets) == "table" and type(secrets.read) == "function"
		and type(secrets.write) == "function" and type(secrets.remove) == "function",
		"Account.new needs a secret store with read, write and remove")
	return setmetatable({client = client, secrets = secrets, user = nil}, Account)
end

-- The credential an Appwrite session answer carries. A session made with a
-- server key returns its `secret`; a client session returns it only as the
-- `a_session_<project>` cookie, which Appwrite also repeats in
-- X-Fallback-Cookies for clients without a cookie jar.
function Account:credential(session, response)
	if type(session) == "table" and type(session.secret) == "string" and session.secret ~= "" then
		return {name = "X-Appwrite-Session", value = session.secret}
	end
	local cookie = "a_session_" .. self.client.project
	local headers = response and response.headers or {}
	local fallback = headers["x-fallback-cookies"]
	if fallback then
		local ok, cookies = pcall(self.client.decode, fallback)
		if ok and type(cookies) == "table" and type(cookies[cookie]) == "string" and cookies[cookie] ~= "" then
			return {name = "Cookie", value = cookie .. "=" .. cookies[cookie]}
		end
	end
	-- NSURLSession joins repeated Set-Cookie headers with ", "; the value
	-- itself has no comma, semicolon or space.
	local pattern = (cookie:gsub("%p", "%%%0")) .. "=([^;,%s]+)"
	local value = (headers["set-cookie"] or ""):match(pattern)
	if value and value ~= "" then return {name = "Cookie", value = cookie .. "=" .. value} end
end

local function encodeSecret(credential)
	return credential.name .. "\n" .. credential.value
end

local function decodeSecret(secret)
	if type(secret) ~= "string" then return nil end
	local name, value = secret:match("^([%w%-]+)\n(.+)$")
	if name then return {name = name, value = value} end
end

local function userOf(value)
	if type(value) ~= "table" or not Client.validId(value["$id"]) then return nil end
	local email = type(value.email) == "string" and value.email or ""
	return {id = value["$id"], email = email, name = value.name or "", anonymous = email == "",
		labels = type(value.labels) == "table" and value.labels or nil}
end

local function invalid(message)
	return {type = "invalid_response", message = message}
end

local function invalidName(name)
	local length = type(name) == "string" and utf8.len(name)
	if length and length >= 1 and length <= 128 then return nil end
	return {type = "invalid_name", message = "Use a display name between 1 and 128 characters."}
end

function Account:forget()
	self.user, self.client.credential = nil, nil
	self.secrets.remove()
end

-- Reads the signed-in user with the current credential.
function Account:load(done)
	return self.client:call({path = "/account"}, function(value, err)
		if err then done(nil, err); return end
		local user = userOf(value)
		if not user then done(nil, invalid("Appwrite sent an account without an ID.")); return end
		self.user = user
		done(user)
	end)
end

-- Keeps the credential of a new session and loads its user.
function Account:adopt(session, response, done)
	local credential = self:credential(session, response)
	if not credential then
		done(nil, invalid("Appwrite opened a session but sent no credential for it."))
		return
	end
	self.client.credential = credential
	self.secrets.write(encodeSecret(credential))
	self:load(done)
end

-- Opens a new anonymous session, forgetting any other.
function Account:anonymous(done)
	self:forget()
	return self.client:call({method = "POST", path = "/account/sessions/anonymous", body = Json.object()},
		function(session, err, response)
			if err then done(nil, err); return end
			self:adopt(session, response, done)
		end)
end

-- At launch: the stored session's user, or a new anonymous one when there
-- is no stored session or Appwrite no longer accepts it. Offline keeps the
-- stored session and reports the network error.
function Account:start(done)
	local credential = decodeSecret(self.secrets.read())
	if not credential then return self:anonymous(done) end
	self.client.credential = credential
	return self:load(function(user, err)
		if user then done(user); return end
		if err.status == 401 then self:anonymous(done); return end
		done(nil, err)
	end)
end

-- Gives the anonymous account an email and password: the same user, so its
-- rows stay its own. `profile` (or nil) is saved on that account first:
-- `{name = "…", prefs = {key = value}}`. `name` is the display name;
-- `prefs` are merged into the account's preferences, which Appwrite
-- replaces as one document, so the keys already there are read and kept.
function Account:register(email, password, profile, done)
	local guest = self.user
	if not (guest and guest.anonymous) then
		done(nil, {type = "account_not_anonymous", message = "Only an anonymous account can be registered."})
		return
	end
	if profile == nil then profile = {} end
	if type(profile) ~= "table" then
		done(nil, invalid("Invalid account profile."))
		return
	end
	local name = profile.name
	if name ~= nil then
		local refusal = invalidName(name)
		if refusal then done(nil, refusal); return end
	end
	local prefs = profile.prefs
	local hasPrefs = type(prefs) == "table" and next(prefs) ~= nil
	local hasProfile = name ~= nil or hasPrefs
	local function sameGuest(err)
		if err then done(nil, err); return false end
		if self.user == guest then return true end
		done(nil, invalid("Could not confirm the guest account. Try again."))
		return false
	end
	local steps = {}
	if name ~= nil then
		table.insert(steps, {
			request = {method = "PATCH", path = "/account/name", body = {name = name}},
			after = function(value)
				if type(value) ~= "table" or value["$id"] ~= guest.id then
					return nil, invalid("Could not confirm the guest account. Try again.")
				end
			end,
		})
	end
	if hasPrefs then
		table.insert(steps, {
			request = {path = "/account/prefs"},
			after = function(value)
				if type(value) ~= "table" then return nil, invalid("Could not read account preferences.") end
				for key, item in pairs(prefs) do value[key] = item end
				return {request = {method = "PATCH", path = "/account/prefs", body = {prefs = value}}}
			end,
		})
	end
	table.insert(steps, {
		request = {method = "PATCH", path = "/account/email", body = {email = email, password = password}},
		complete = function(value)
			local user = userOf(value)
			if not user then done(nil, invalid("Appwrite sent an account without an ID.")); return end
			self.user = user
			done(user)
		end,
	})
	local function runNext()
		local step = table.remove(steps, 1)
		if not step then return end
		return self.client:call(step.request, function(value, err)
			if hasProfile then
				if not sameGuest(err) then return end
			elseif err then
				done(nil, err)
				return
			end
			if step.after then
				local following, stepError = step.after(value)
				if stepError then done(nil, stepError); return end
				if following then table.insert(steps, 1, following) end
			end
			if step.complete then step.complete(value); return end
			runNext()
		end)
	end
	return runNext()
end

-- Changes the display name. The user stays the same table: it is the same
-- account, and its rows stay loaded.
function Account:rename(name, done)
	local user = self.user
	if not user then return done(nil, invalid("There is no account to name.")) end
	local refusal = invalidName(name)
	if refusal then return done(nil, refusal) end
	return self.client:call({method = "PATCH", path = "/account/name", body = {name = name}}, function(value, err)
		if err then return done(nil, err) end
		if type(value) ~= "table" or value["$id"] ~= user.id then
			return done(nil, invalid("Could not confirm the account. Try again."))
		end
		user.name = name
		done(user)
	end)
end

-- Keep the guest credential in place until the public exchange succeeds.
local function openSession(self, path, body, done)
	return self.client:call({method = "POST", path = path, body = body, public = true},
		function(session, err, response)
			if err then done(nil, err); return end
			self:adopt(session, response, done)
		end)
end

function Account:signIn(email, password, done)
	return openSession(self, "/account/sessions/email", {email = email, password = password}, done)
end

function Account:signInWithToken(userId, secret, done)
	return openSession(self, "/account/sessions/token", {userId = userId, secret = secret}, done)
end

-- Emails a six-digit code that lets its reader choose a new password, and
-- keeps `recovery = {id, email}`, the request the code answers. The server
-- answers alike whether or not anyone has that email.
function Account:requestReset(email, done)
	return self.client:call({method = "POST", path = "/account/recovery/otp", body = {email = email}, public = true},
		function(token, err)
			if err then done(nil, err); return end
			if type(token) ~= "table" or not Client.validId(token["$id"]) then
				done(nil, invalid("Could not start the password reset. Try again."))
				return
			end
			self.recovery = {id = token["$id"], email = email}
			done(true)
		end)
end

-- Sets the new password with the emailed code, then signs in with it: the
-- reset itself opens no session. A refused code keeps the request, to retry.
function Account:resetPassword(code, password, done)
	local recovery = self.recovery
	if not recovery then
		done(nil, {type = "no_recovery", message = "Request a new code to reset your password."})
		return
	end
	return self.client:call({method = "PUT", path = "/account/recovery/otp", public = true,
		body = {tokenId = recovery.id, secret = code, password = password}}, function(_, err)
			if err then
				if err.type == "user_invalid_token" then
					err.message = "That code is incorrect or has expired. Check it, or send a new one."
				end
				done(nil, err)
				return
			end
			self.recovery = nil
			self:signIn(recovery.email, password, done)
		end)
end

-- Ends the session here and on the server. The next start opens a new
-- anonymous account; a session the server already dropped still signs out.
function Account:signOut(done)
	return self.client:call({method = "DELETE", path = "/account/sessions/current"}, function(_, err)
		if err and err.status ~= 401 then done(nil, err); return end
		self:forget()
		done(true)
	end)
end

return Account
