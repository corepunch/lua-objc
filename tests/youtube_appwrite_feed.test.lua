local t = require("TestKit")
local Feed = require("apps.youtube.services.Subscriptions")
local records = {}
for i = 1, 51 do table.insert(records, {channelId = "UC" .. i}) end
local calls = {}
local api = {}
function api:uploadPlaylists(channels, done)
	table.insert(calls, #channels)
	done(channels)
end
function api:uploads(playlist, done)
	done({{id = playlist, publishedAt = "2026-01-01"}})
end
function api:withPlaybackDetails(rows, done) done(rows) end
local online = {list = function(_, tableName, done)
	t.assertEqual(tableName, "subscriptions")
	done(records)
end}
local feed = Feed.new(api, online)
local result
feed:load(function(rows) result = rows end)
t.assertEqual(calls[1], 50)
t.assertEqual(calls[2], 1)
t.assertEqual(#result, 50, "the feed keeps its newest fifty uploads")
feed:load(function(rows) t.assertEqual(rows, result, "the feed reuses its cache") end)
