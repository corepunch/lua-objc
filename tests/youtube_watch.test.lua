local t = require("TestKit")
local ns = require("AppKit")
local YouTube = require("apps.youtube.services.YouTube")
local WatchDetails = require("apps.youtube.controllers.WatchDetails")

local requests = {}
local api = YouTube.new(function(request, done)
	local entry = {request = request, done = done}
	table.insert(requests, entry)
	return function() entry.cancelled = true end
end, ns.json_parse, "test-key")
local function latest() return requests[#requests] end
local function reply(status, body) latest().done({status = status, body = body}) end
local id = "M7lc1UVf-VE"

local description
api:videoDetails(id, function(value) description = value end)
t.expect(latest().request.url:find("part=snippet,statistics", 1, true) ~= nil)
reply(200, '{"items":[{"snippet":{"description":"First line\\nSecond line","publishedAt":"2024-06-01T00:00:00Z"},"statistics":{"viewCount":"1200","commentCount":"16"}}]}')
t.assertEqual(description.description, "First line\nSecond line", "plain description keeps its line breaks")
t.assertEqual(description.views, 1200)
t.assertEqual(description.commentCount, 16)

local threads, nextPage
api:comments(id, "time", "second/page", function(rows, _, next) threads, nextPage = rows, next end)
t.expect(latest().request.url:find("textFormat=plainText", 1, true) ~= nil)
t.expect(latest().request.url:find("pageToken=second%2Fpage", 1, true) ~= nil)
t.expect(latest().request.url:find("order=time", 1, true) ~= nil)
t.assertEqual(latest().request.headers["X-Goog-Api-Key"], "test-key")
reply(200, '{"nextPageToken":"third","items":[{"snippet":{"totalReplyCount":2,"topLevelComment":{"id":"root","snippet":{"authorDisplayName":"Ana","textDisplay":"A & B","likeCount":3}}}}]}')
t.assertEqual(threads[1].text, "A & B")
t.assertEqual(threads[1].replyCount, 2)
t.assertEqual(nextPage, "third")
local disabled
api:comments(id, "relevance", nil, function(rows, message, _, reason)
	t.assertEqual(rows, nil)
	t.expect(message:find("turned off", 1, true) ~= nil)
	disabled = reason
end)
reply(403, '{"error":{"errors":[{"reason":"commentsDisabled"}]}}')
t.assertEqual(disabled, "commentsDisabled")
api:replies("root", nil, function(rows) t.assertEqual(rows[1].text, "Reply") end)
t.expect(latest().request.url:find("comments?part=snippet&parentId=root", 1, true) ~= nil)
reply(200, '{"items":[{"id":"child","snippet":{"authorDisplayName":"Kim","textDisplay":"Reply"}}]}')

local rendered
local details = WatchDetails.new(api, {update = function(_, value) rendered = value end}, nil,
	function(_, work) return work() end)
details:open(id)
local descriptionRequest, commentRequest = latest(), requests[#requests - 1]
t.expect(rendered.video.loading and rendered.comments.request ~= nil)
rendered.actions["sort-time"]()
t.expect(commentRequest.cancelled, "changing sort cancels the previous comment request")
reply(200, '{"nextPageToken":"cursor","items":[{"snippet":{"totalReplyCount":1,"topLevelComment":{"id":"root","snippet":{"authorDisplayName":"Ana","textDisplay":"Full comment."}}}}]}')
t.assertEqual(rendered.comments.rows[1].text, "Full comment.")
rendered.actions.moreComments()
reply(200, '{"nextPageToken":"cursor","items":[{"snippet":{"topLevelComment":{"id":"root","snippet":{"textDisplay":"Duplicate"}}}}]}')
t.assertEqual(#rendered.comments.rows, 1, "overlapping pages produce one comment and reply action")
t.assertEqual(rendered.comments.nextPage, nil, "a repeated cursor ends the thread")
rendered.actions["replies-root"]()
reply(200, '{"items":[{"id":"child","snippet":{"authorDisplayName":"Kim","textDisplay":"Full reply."}}]}')
t.assertEqual(rendered.comments.replies.root.rows[1].text, "Full reply.")
details:open("aqz-KE-bpKQ")
t.expect(descriptionRequest.cancelled, "opening another video cancels the description request")
descriptionRequest.done({status = 200, body = '{"items":[{"snippet":{"description":"Old"}}]}'})
t.assertEqual(rendered.video.id, "aqz-KE-bpKQ", "stale details do not replace the current video")
t.assertEqual(#rendered.comments.rows, 0)
details:close()
t.expect(latest().cancelled)

local url, headers = YouTube.embed(id, false)
t.assertEqual(url, "https://www.youtube.com/embed/" .. id, "the embed uses YouTube’s default controls")
t.assertEqual(headers.Referer, "https://org.luaobjc.youtube-browser")
t.assertEqual((YouTube.embed(id, true)), url .. "?autoplay=1")
t.assertThrows(function() YouTube.embed("../watch") end)

local ChannelUploads = require("apps.youtube.services.ChannelUploads")
local uploadReply, uploadCancelled
local load = {
	channels = function(_, _, done)
		done({{id = "test", uploads = "upload-playlist"}})
		return function() error("a completed stage must not be cancelled") end
	end,
	uploads = function(_, _, done)
		uploadReply = done
		return function() uploadCancelled = true end
	end,
	withPlaybackDetails = function() error("a late reply must not start another request") end,
}
local cancelUploads = ChannelUploads.load(load, "test", function() error("a cancelled shelf must not render") end)
cancelUploads()
t.expect(uploadCancelled, "cancelling the channel shelf cancels the active uploads stage")
uploadReply({})
os.exit(t.summary() and 0 or 1)
