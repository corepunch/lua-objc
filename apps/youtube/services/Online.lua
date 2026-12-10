local Rows = require("data.appwrite.rows")
local Query = require("data.appwrite.query")
local Json = require("data.appwrite.json")

local Online = {}
Online.__index = Online

function Online.new(backend, decode)
	return setmetatable({backend = backend, rows = backend.rows, account = backend.account, decode = decode}, Online)
end

function Online:start(done)
	self.backend:start(done)
end

function Online:list(tableName, done)
	local records, cancelled, cancel = {}, false, nil
	local function page(after)
		local queries = {Query.limit(100)}
		if after then table.insert(queries, (Query.cursorAfter(after))) end
		cancel = self.rows:list(tableName, queries, function(rows, err)
			if cancelled then return end
			if err then return done(nil, err.message) end
			for _, row in ipairs(rows) do table.insert(records, row) end
			if #rows == 100 then return page(rows[#rows].id) end
			done(records)
		end)
	end
	page()
	return function() cancelled = true; if cancel then cancel() end end
end

function Online:write(kind, id, value, done)
	return self:command({kind = kind, id = id, value = value == nil and Json.null or value}, done)
end

function Online:command(input, done)
	if not self.account.user then return done(nil, "Connect to your account first.") end
	return self.backend.client:call({method = "POST", path = "/functions/video-browser-data/executions", body = {
		body = Json.encode(input), async = false,
	}}, function(execution, err)
		if err then return done(nil, err.message) end
		local ok, result = pcall(self.decode, execution.responseBody or "")
		if execution.status ~= "completed" or not ok or type(result) ~= "table" or not result.ok then
			return done(nil, ok and type(result) == "table" and result.error or "Could not save your changes.")
		end
		done(true, nil, result)
	end)
end

return Online
