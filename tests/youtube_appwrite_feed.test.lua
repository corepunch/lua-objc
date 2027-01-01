local t = require("TestKit")
local Feed = require("apps.youtube.services.Subscriptions")
local channels = {}
for i = 1, 51 do table.insert(channels, "UC" .. i) end
local calls = {}
local api = {}
function api:uploadPlaylists(batch, done)
	table.insert(calls, #batch)
	done(batch)
end
function api:uploads(playlist, done)
	done({{id = playlist, channelId = playlist, publishedAt = "2026-01-01"}})
end
function api:withPlaybackDetails(rows, done) done(rows) end
local feed = Feed.new(api, function() return channels end)
local result
feed:load(function(rows) result = rows end)
t.assertEqual(calls[1], 50)
t.assertEqual(calls[2], 1)
t.assertEqual(#result, 50, "the feed includes fifty distinct subscribed channels")
feed:load(function(rows) t.assertEqual(rows, result, "the feed reuses its cache") end)
os.exit(t.summary() and 0 or 1)
