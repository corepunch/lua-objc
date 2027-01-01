local t = require("TestKit")
local ns = require("AppKit")
local YouTube = require("apps.youtube.services.YouTube")
local WatchDetails = require("apps.youtube.controllers.watch.WatchDetails")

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
reply(200, '{"items":[{"snippet":{"description":"First line\\nSecond line","publishedAt":"2024-06-01T00:00:00Z"},"statistics":{"viewCount":"1200","likeCount":"12345","commentCount":"16"}}]}')
t.assertEqual(description.description, "First line\nSecond line", "plain description keeps its line breaks")
t.assertEqual(description.views, 1200)
t.assertEqual(description.likes, 12345)
do
	local xml = require("ui.xml")
	local format = require("apps.youtube.helpers.VideoFormat")
	local function noop() end
	local function buttons(likes)
		local bar, refs = xml.renderFile("apps/youtube/views/pages/watch/WatchBar.etlua", {
			resources = xml.loadResources("apps/youtube/resources.xml"), title = "Example",
			likes = likes, likeTitle = likes and format.compactCount(likes), rating = "like",
			savePlaylists = {}, shareURL = YouTube.watchURL(id), libraryDisabled = false,
			actions = {like = noop, dislike = noop, watchLater = noop, newVideoPlaylist = noop},
		}, ns)
		bar.size = ns.Size(620, 60)
		bar:layout(620)
		return refs
	end
	local refs = buttons(description.likes)
	t.assertEqual(refs.like.title, "12K")
	t.expect(refs.like.frame.size.width > refs.dislike.frame.size.width, "the count has room beside the thumb")
	t.assertEqual(refs.like.accessibilityLabel, "Remove Like, 12345 YouTube likes")
	t.assertEqual(refs.dislike.title, "")
	t.assertEqual(buttons(0).like.title, "0")
	t.assertEqual(buttons(nil).like.title, "")
end
t.assertEqual(description.commentCount, 16)

local threads, nextPage
api:comments(id, "time", "second/page", function(rows, _, next) threads, nextPage = rows, next end)
t.expect(latest().request.url:find("textFormat=plainText", 1, true) ~= nil)
t.expect(latest().request.url:find("pageToken=second%2Fpage", 1, true) ~= nil)
t.expect(latest().request.url:find("order=time", 1, true) ~= nil)
t.assertEqual(latest().request.headers["X-Goog-Api-Key"], "test-key")
reply(200, '{"nextPageToken":"third","items":[{"snippet":{"totalReplyCount":2,"topLevelComment":{"id":"root","snippet":{"authorDisplayName":"Ana","authorChannelId":{"value":"UC-ana"},"textDisplay":"A & B","likeCount":3}}}}]}')
t.assertEqual(threads[1].text, "A & B")
t.assertEqual(threads[1].replyCount, 2)
t.assertEqual(threads[1].channelId, "UC-ana")
t.assertEqual(nextPage, "third")
local disabled
api:comments(id, "relevance", nil, function(rows, message, _, reason)
	t.assertEqual(rows, nil)
	t.expect(message:find("turned off", 1, true) ~= nil)
	disabled = reason
end)
reply(403, '{"error":{"errors":[{"reason":"commentsDisabled"}]}}')
t.assertEqual(disabled, "commentsDisabled")
api:replies("root", nil, function(rows)
	t.assertEqual(rows[1].text, "Reply")
	t.assertEqual(rows[1].channelId, "UC-kim")
end)
t.expect(latest().request.url:find("comments?part=snippet&parentId=root", 1, true) ~= nil)
reply(200, '{"items":[{"id":"child","snippet":{"authorDisplayName":"Kim","authorChannelId":{"value":"UC-kim"},"textDisplay":"Reply"}}]}')

local rendered
local details = WatchDetails.new(api, {update = function(_, value) rendered = value end}, nil,
	function(_, work) return work() end, function() error("Unexpected navigation") end)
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

local url, headers = YouTube.embed(id)
t.assertEqual(url, "https://www.youtube.com/embed/" .. id .. "?autoplay=1",
	"the embed uses YouTube’s default controls and plays when opened")
t.assertEqual(headers.Referer, "https://org.luaobjc.youtube-browser")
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
local VideoFormat = require("apps.youtube.helpers.VideoFormat")
t.assertEqual(VideoFormat.playerRatio(640, 479), 4 / 3, "rounded embed dimensions still select 4:3")
t.assertEqual(VideoFormat.playerRatio(640, 360), nil, "widescreen uses the default")
t.assertEqual(VideoFormat.playerRatio(360, 640), nil, "portrait keeps its own layout")
t.assertEqual(VideoFormat.playerRatio(640, 0), nil, "invalid dimensions use the default")
t.assertEqual(VideoFormat.playerRatio(nil, nil), nil, "missing dimensions use the default")
t.assertEqual(VideoFormat.isShort(146, 360, 640, "2024-10-15T12:00:00Z"), true, "new portrait clips use the three-minute limit")
t.assertEqual(VideoFormat.isShort(146, 360, 640, "2024-10-14T12:00:00Z"), false, "older uploads use the old limit")
t.assertEqual(VideoFormat.isShort(60, 480, 480, "2024-10-14"), true, "square legacy Shorts use the same format group")
t.assertEqual(VideoFormat.isShort(56, 640, 360, "2026-12-10"), false, "duration alone does not hide a landscape clip")
t.assertEqual(VideoFormat.isShort(181, 360, 640, "2026-12-10"), false, "long portrait videos are not Shorts")
t.assertEqual(VideoFormat.isShort(59, nil, nil, "2026-12-10"), nil, "unknown format does not imply a Short")
t.assertEqual(VideoFormat.isShort(0, 360, 640, "2026-12-10"), nil, "live or missing duration is not a Short")
local shortResults
api:shorts(function(rows) shortResults = rows end)
t.expect(latest().request.url:find("q=%23shorts", 1, true) ~= nil)
reply(200, '{"items":[{"id":{"videoId":"M7lc1UVf-VE"},"snippet":{"title":"Portrait","publishedAt":"2026-12-09"}},{"id":{"videoId":"aqz-KE-bpKQ"},"snippet":{"title":"Landscape","publishedAt":"2026-12-09"}}]}')
t.expect(latest().request.url:find("part=contentDetails,player", 1, true) ~= nil)
t.expect(latest().request.url:find("maxHeight=640", 1, true) ~= nil)
reply(200, '{"items":[{"id":"M7lc1UVf-VE","contentDetails":{"duration":"PT2M26S"},"player":{"embedWidth":"360","embedHeight":"640"}},{"id":"aqz-KE-bpKQ","contentDetails":{"duration":"PT56S"},"player":{"embedWidth":"640","embedHeight":"360"}}]}')
t.assertEqual(#shortResults, 1)
t.assertEqual(shortResults[1].id, "M7lc1UVf-VE", "the Shorts grid source excludes short-duration landscape results")

local CommentAge = require("apps.youtube.helpers.CommentAge")
local today = {year = 2026, month = 12, day = 10}
t.assertEqual(CommentAge.label("2026-12-10T00:00:00Z", today), "Today")
t.assertEqual(CommentAge.label("2026-12-09", today), "1 day ago")
t.assertEqual(CommentAge.label("2026-12-08", today), "2 days ago")
t.assertEqual(CommentAge.label("2026-09-10", today), "3 months ago")
t.assertEqual(CommentAge.label("2025-12-10", today), "1 year ago")
t.assertEqual(CommentAge.label("2024-12-10", today), "2 years ago")
t.assertEqual(CommentAge.label("2024-02-28", {year = 2024, month = 3, day = 1}), "2 days ago")
t.assertEqual(CommentAge.label(nil, today), nil)

os.exit(t.summary() and 0 or 1)
