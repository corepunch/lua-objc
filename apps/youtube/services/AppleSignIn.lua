local Json = require("data.appwrite.json")

-- The Apple identity token stays in this exchange. Only the resulting
-- Appwrite session goes to the same Keychain entry as email sign-in.
return function(backend, agreement, authorize, linking)
	local account, client = backend.account, backend.client
	local user = account.user
	if backend.accountBusy or not user or (linking and (user.anonymous or user.appleLinked))
		or (not linking and not user.anonymous) then return end
	backend.accountBusy = true
	backend:afterWrites(function()
		backend:accountStep(function(done)
			local function fail()
				done(nil, {message = linking and "Couldn’t link Apple. Please try again." or "Couldn’t sign in with Apple. Please try again."})
			end
			local function execute(body, nextStep)
				client:call({method = "POST", path = "/functions/video-browser-data/executions",
					body = {body = Json.encode(Json.object(body)), async = false, method = "POST",
						headers = {["Content-Type"] = "application/json"}}}, function(execution, err)
					if err or not execution or execution.status ~= "completed" then return fail() end
					local ok, result = pcall(client.decode, execution.responseBody or "")
					if not ok or type(result) ~= "table" then return fail() end
					if execution.responseStatusCode == 409 and result.error == "An account already uses this email address." then
						return done(nil, {message = "This email already has a Video Browser account. Go back, sign in with your email and password, then choose Link Apple Account."})
					end
					if linking and execution.responseStatusCode == 422 then
						return done(nil, {message = "Use the Apple Account that shares the email shown in your profile."})
					end
					if linking and execution.responseStatusCode == 409 then
						return done(nil, {message = "This Apple Account or Video Browser account is already linked."})
					end
					if result.ok ~= true then return fail() end
					nextStep(result)
				end)
			end
			execute({action = linking and "appleLinkChallenge" or "appleChallenge"}, function(challenge)
				if type(challenge.nonce) ~= "string" or challenge.nonce == "" then return fail() end
				authorize(challenge.nonce, function(token, message)
					if not token then return done(nil, {message = message}) end
					execute({action = linking and "appleLink" or "appleSignIn", identityToken = token, agreement = agreement}, function(result)
						if linking then
							if result.linked ~= true or user ~= account.user then return fail() end
							user.appleLinked = true
							return done(true)
						end
						if type(result.userId) ~= "string" or type(result.secret) ~= "string"
							or result.secret == "" then return fail() end
						account:signInWithToken(result.userId, result.secret, done)
					end)
				end)
			end)
		end, not linking)
	end)
end
