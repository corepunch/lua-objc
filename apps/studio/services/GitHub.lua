local GitHub = {}
GitHub.__index = GitHub
function GitHub.new(device)
	return setmetatable({device=device},GitHub)
end
function GitHub:request(method, path, token, body, done)
	if not token or token=="" then done(nil,"Connect your GitHub account first"); return end
	return self.device.request(method,path,token,body,function(result,err)
		if err then done(nil,err); return end
		done(result)
	end)
end
-- Only the short user code crosses into the sheet. Cancellation also
-- invalidates a scheduled poll or a reply already queued by the transport.
function GitHub:authorize(showCode, done)
	local device, clientID = self.device, "Ov23li9PluoeafdqXuGE"
	local pending, stopped
	local function finish(token, err)
		stopped = true
		done(token, err)
	end
	pending = device.oauth("device/code", {client_id=clientID, scope="repo"}, function(code, err)
		if stopped then return end
		if not code or type(code.device_code) ~= "string" or type(code.user_code) ~= "string" or type(code.expires_in) ~= "number" then
			finish(nil, err or "Could not get a GitHub sign-in code.")
			return
		end
		local expires = os.time() + code.expires_in
		local interval = math.max(tonumber(code.interval) or 5, 5)
		showCode(code.user_code)
		local function poll()
			if stopped then return end
			if os.time() >= expires then finish(nil, "Code expired. Sign in again."); return end
			pending = device.oauth("oauth/access_token", {
				client_id=clientID, device_code=code.device_code,
				grant_type="urn:ietf:params:oauth:grant-type:device_code",
			}, function(result, detail)
				if stopped then return end
				if result and type(result.access_token) == "string" and result.access_token:match("%S") then
					finish(result.access_token)
				elseif result and (result.error == "authorization_pending" or result.error == "slow_down") then
					if result.error == "slow_down" then interval = math.max(interval + 5, tonumber(result.interval) or 0) end
					device.after(interval, poll)
				else
					finish(nil, detail or "GitHub sign-in ended. Try again.")
				end
			end)
		end
		device.after(interval, poll)
	end)
	return function()
		stopped = true
		if type(pending) == "function" then pending() elseif pending then pending:cancel() end
	end
end
function GitHub:connect(token, done)
	return self:request("GET","/user",token,nil,function(user,err)
		if not user then done(nil,err); return end
		if type(user.login)~="string" or type(user.id)~="number" then done(nil,"GitHub returned an invalid account"); return end
		done(user)
	end)
end
function GitHub:repository(owner,name,done)
	return self:request("GET","/repos/"..owner.."/"..name,self.device.credentials.read(),nil,done)
end
function GitHub:create(owner,name,private,login,done)
	local path=owner:lower()==login:lower() and "/user/repos" or ("/orgs/"..owner.."/repos")
	return self:request("POST",path,self.device.credentials.read(),{name=name,private=private,auto_init=false},done)
end
function GitHub:link(versions, owner, name, repository, branch)
	if not repository or type(repository.full_name)~="string" or repository.full_name:lower()~=(owner.."/"..name):lower() then return nil,"GitHub returned a different repository" end
	if repository.permissions and repository.permissions.push==false then return nil,"This account cannot push to that repository" end
	return versions.repo:setRemote("origin","https://github.com/"..owner.."/"..name..".git",branch)
end
function GitHub:push(versions,author,done)
	local token=self.device.credentials.read()
	if not token or token=="" then done(nil,"Connect your GitHub account first"); return end
	local commit,err=versions:record("Publish from Lua Studio",author)
	if commit==nil then done(nil,err); return end
	return versions.repo:push("origin",{username="x-access-token",token=token},done)
end
return GitHub
