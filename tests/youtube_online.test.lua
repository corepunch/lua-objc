local t = require("TestKit")
local ns = require("AppKit")
local Online = require("apps.youtube.services.Online")
local pages, request
pages = 0
local backend = {account = {user = {id = "alice"}}}
backend.rows = {list = function(_, tableName, queries, done)
	t.assertEqual(tableName, "subscriptions")
	pages = pages + 1
	local rows = {}
	if pages == 1 then
		for i = 1, 100 do table.insert(rows, {id = "row" .. i}) end
	else
		t.assertEqual(queries[2].method, "cursorAfter")
		t.assertEqual(queries[2].values[1], "row100")
		table.insert(rows, {id = "last"})
	end
	done(rows)
end}
backend.client = {call = function(_, call, done)
	request = call
	done({status = "completed", responseBody = '{"ok":true}'})
end}
local online = Online.new(backend, ns.json_parse)
online:list("subscriptions", function(rows)
	t.assertEqual(#rows, 101)
	t.assertEqual(rows[101].id, "last")
end)
online:write("rating", "M7lc1UVf-VE", nil, function(ok) t.expect(ok) end)
t.assertEqual(request.path, "/functions/video-browser-data/executions")
t.expect(request.body.body:find('"value":null', 1, true), "clearing a rating sends JSON null")
backend.account.user = nil
online:write("rating", "M7lc1UVf-VE", "like", function(ok, message)
	t.expect(not ok and message ~= nil, "writes require an account")
end)
