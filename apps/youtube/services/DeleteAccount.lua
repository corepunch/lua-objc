local Json = require("data.appwrite.json")

-- Wait for saves already in flight and bind the confirmation to the session
-- the person saw. A failed deletion must keep the session for a retry.
return function(backend, decode)
	local account, user = backend.account, backend.account.user
	if not user or backend.accountBusy then return end
	backend.accountBusy = true
	backend:afterWrites(function()
		backend:accountStep(function(done)
			local body = Json.encode(Json.object({action = "deleteAccount", confirm = user.id}))
			backend.client:call({method = "POST", path = "/functions/video-browser-data/executions",
				body = {body = body, async = false, method = "POST", headers = {["Content-Type"] = "application/json"}}}, function(execution, err)
				if err then return done(nil, err) end
				local ok, result = pcall(decode, execution.responseBody or "")
				if execution.status ~= "completed" or not ok or type(result) ~= "table" or result.deleted ~= true then
					return done(nil, {message = "Could not finish deleting the account. Please try again."})
				end
				account:forget()
				done(true)
			end)
		end, true)
	end)
end
