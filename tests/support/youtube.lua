-- An Appwrite in memory for the Video Browser tests: no network. The row
-- requests of lua/data/appwrite/rows.lua are answered from `tables`, whose
-- rows are the store's records (`id`, not `$id`), and the app's
-- `video-browser-data` function from `recommend()`. Every request is kept in
-- `sent` and answered at once, through the real client and backend.
--
--   local fake = Fake.new({tables = {subscriptions = {{id = "s1", channelId = "UC-1"}}}})
--   local app = Controller.new(api, fake.backend, library)
--   fake.recommend = function() return {video} end          -- For You
--   fake.refuse = function(request, path) return "Offline" end  -- a refused request
--   fake.hold = true … fake.release()   -- answers later, as the network does
local Json = require("data.appwrite.json")
local ns = require("AppKit")
local Client = require("data.appwrite.client")
local Backend = require("data.backend")

local Fake = {}

local ENDPOINT = "https://appwrite.test/v1"

local function unescape(text)
	return (text:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

local function appwriteRow(record)
	local row = Json.object()
	for key, value in pairs(record) do
		if key == "id" or key == "createdAt" then row["$" .. key] = value else row[key] = value end
	end
	return row
end

function Fake.new(options)
	options = options or {}
	-- `permissions[rowId]` are those the app created the row with.
	local fake = {tables = options.tables or {}, permissions = {}, sent = {}, held = {}, executions = 0, created = 0}
	local function reply(done, status, body)
		done({status = status, headers = {}, body = body and Json.encode(body) or ""})
	end
	local answer
	local function http(request, done)
		table.insert(fake.sent, request)
		if fake.hold then
			table.insert(fake.held, function() answer(request, done) end)
			return
		end
		answer(request, done)
	end
	-- Answers what was held, oldest first.
	function fake.release()
		fake.hold = false
		local held = fake.held
		fake.held = {}
		for _, send in ipairs(held) do send() end
	end
	answer = function(request, done)
		local path, query = request.url:sub(#ENDPOINT + 1):match("^([^?]*)%??(.*)$")
		local refusal = fake.refuse and fake.refuse(request, path)
		if refusal then return reply(done, 500, Json.object({message = refusal})) end
		if path == "/functions/video-browser-data/executions" and ns.json_parse(ns.json_parse(request.body).body).action == "deleteAccount" then
			return reply(done, 201, Json.object({status = "completed", responseBody = '{"deleted":true}'}))
		end
		if path == "/functions/video-browser-data/executions" then
			fake.executions = fake.executions + 1
			local answer = Json.object({ok = true, videos = fake.recommend and fake.recommend() or {}})
			return reply(done, 201, Json.object({status = "completed", responseBody = Json.encode(answer)}))
		end
		local name, id = path:match("^/tablesdb/video%-browser/tables/([^/]+)/rows/?(.*)$")
		assert(name, "unexpected request " .. request.method .. " " .. request.url)
		local rows = fake.tables[name] or {}
		fake.tables[name] = rows
		if request.method == "GET" then
			local limit, after
			for value in query:gmatch("=([^&]+)") do
				local item = ns.json_parse(unescape(value))
				if item.method == "limit" then limit = item.values[1] end
				if item.method == "cursorAfter" then after = item.values[1] end
			end
			local window, started = {}, after == nil
			for _, row in ipairs(rows) do
				if started and (not limit or #window < limit) then table.insert(window, (appwriteRow(row))) end
				if row.id == after then started = true end
			end
			return reply(done, 200, Json.object({total = #rows, rows = window}))
		end
		if request.method == "POST" then
			local body = ns.json_parse(request.body)
			fake.created = fake.created + 1
			local row = body.data
			row.id, row.createdAt = body.rowId, string.format("2026-12-11T10:%02d:%02d.000+00:00", fake.created // 60, fake.created % 60)
			fake.permissions[row.id] = body.permissions
			table.insert(rows, row)
			return reply(done, 201, appwriteRow(row))
		end
		for index, row in ipairs(rows) do
			if row.id == id then
				if request.method == "DELETE" then
					table.remove(rows, index)
					return reply(done, 204)
				end
				for key, value in pairs(ns.json_parse(request.body).data) do row[key] = value end
				return reply(done, 200, appwriteRow(row))
			end
		end
		reply(done, 404, Json.object({message = "Row not found."}))
	end
	local account = options.account or {user = {id = "fixture-user", anonymous = true}}
	account.start = account.start or function(self, done) done(self.user) end
	fake.account = account
	fake.backend = Backend.new({
		client = Client.new({endpoint = ENDPOINT, project = "fixture", http = http, decode = ns.json_parse}),
		account = account, database = "video-browser",
	})
	return fake
end

-- The rows of `name` whose fields equal `where`.
function Fake.rows(fake, name, where)
	local found = {}
	for _, row in ipairs(fake.tables[name] or {}) do
		local matches = true
		for key, value in pairs(where or {}) do
			if row[key] ~= value then matches = false end
		end
		if matches then table.insert(found, row) end
	end
	return found
end

return Fake
