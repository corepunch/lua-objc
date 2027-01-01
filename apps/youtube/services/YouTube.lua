local Verified = require("apps.youtube.services.Verified")
local YouTube = {}
YouTube.__index = YouTube

local API = "https://www.googleapis.com/youtube/v3/"
local SNIPPET_FIELDS = "title,channelTitle,channelId,publishedAt,thumbnails(medium(url),default(url))"
local PLAYBACK_FIELDS = "contentDetails(duration),player(embedWidth,embedHeight),statistics(viewCount,likeCount)"
local PLAYER_BOUNDS = "&maxWidth=640&maxHeight=640"
local VideoFormat = require("apps.youtube.helpers.VideoFormat")
local HOME_CHARTS = require("apps.youtube.helpers.Categories").charts()
local SHELF_LIMIT = 10
local PAGE_SIZE = 25
local CHANNEL_PAGE_SIZE = 50
local COMMENT_PAGE_SIZE = 20
local TIMEOUT = 15
local REFERER = "https://org.luaobjc.youtube-browser"

local function encode(value)
	return (value:gsub("([^A-Za-z0-9._~%-])", function(byte)
		return string.format("%%%02X", byte:byte())
	end))
end

local entities = {amp = "&", lt = "<", gt = ">", quot = '"', apos = "'"}

local function decodeTitle(value)
	return (value:gsub("&(#?[%w]+);", function(entity)
		local number = entity:match("^#(%d+)$")
		local hex = entity:match("^#[xX]([%da-fA-F]+)$")
		local codepoint = (hex and tonumber(hex, 16)) or tonumber(number)
		if codepoint and codepoint > 0 and codepoint <= 0x10ffff
			and (codepoint < 0xd800 or codepoint > 0xdfff) then
			return utf8.char(codepoint)
		end
		return entities[entity]
	end))
end

local function isVideoID(id)
	return type(id) == "string" and #id == 11 and id:match("^[%w_%-]+$") ~= nil
end

local function durationSeconds(iso)
	if type(iso) ~= "string" or not iso:match("^P[%dDTHMS]+$") then return nil end
	local parts = {D = 0, H = 0, M = 0, S = 0}
	for value, unit in iso:gmatch("(%d+)([DHMS])") do parts[unit] = tonumber(value) end
	return parts.D * 86400 + parts.H * 3600 + parts.M * 60 + parts.S
end

local function displayDuration(seconds)
	if not seconds or seconds <= 0 then return nil end
	if seconds >= 3600 then
		return string.format("%d:%02d:%02d", seconds // 3600, seconds // 60 % 60, seconds % 60)
	end
	return string.format("%d:%02d", seconds // 60, seconds % 60)
end

-- The standalone launcher runs in Contents/Resources. A source checkout
-- takes its key from the shell and never needs a Keychain entry for browsing.
function YouTube.configured(http, parseJSON)
	local file <close> = io.open("youtube-api-key", "r")
	local key = file and file:read("*l") or os.getenv("YOUTUBE_API_KEY")
	return YouTube.new(http, parseJSON, key)
end

function YouTube.new(http, parseJSON, apiKey)
	return setmetatable({http = http, parseJSON = parseJSON, apiKey = apiKey}, YouTube)
end

function YouTube:_request(endpoint, parameters, fields, done)
	if not self.apiKey or self.apiKey == "" then
		done(nil, "This copy of Video Browser is missing its YouTube configuration.")
		return
	end
	local url = API .. endpoint .. "?" .. parameters .. "&fields=" .. encode(fields)
	local headers = {["X-Goog-Api-Key"] = self.apiKey}
	return self.http({url = url, headers = headers, timeout = TIMEOUT}, function(response)
		if not response then
			return done(nil, "Couldn’t reach YouTube. Check your connection and try again.")
		end
		local ok, data = pcall(self.parseJSON, response.body)
		if response.status ~= 200 then
			local details = ok and type(data) == "table" and type(data.error) == "table" and data.error.errors
			local reason = type(details) == "table" and type(details[1]) == "table" and details[1].reason
			if reason == "videoChartNotFound" then return done({}) end
			if reason == "commentsDisabled" then
				return done(nil, "Comments are turned off for this video.", nil, reason)
			end
			if reason == "quotaExceeded" or reason == "dailyLimitExceeded" or response.status == 429 then
				return done(nil, "The YouTube Data API quota is exhausted. Try again later.")
			end
			if response.status == 400 or response.status == 401 or response.status == 403 then
				return done(nil, "YouTube declined the request. Check the API key and enable YouTube Data API v3.")
			end
			return done(nil, "The YouTube request failed. Try again later.")
		end
		if not ok or type(data) ~= "table" or type(data.items) ~= "table" then
			return done(nil, "YouTube returned an unreadable response.")
		end
		done(data.items, nil, data.nextPageToken)
	end)
end

local function thumbnailURL(snippet)
	local thumbnails = type(snippet.thumbnails) == "table" and snippet.thumbnails
	local image = thumbnails and (thumbnails.medium or thumbnails.default)
	return type(image) == "table" and type(image.url) == "string" and image.url:match("^https://.+") or ""
end

local function videoRow(id, snippet)
	if not isVideoID(id) or type(snippet) ~= "table" or type(snippet.title) ~= "string" then return nil end
	local channel = snippet.videoOwnerChannelTitle or snippet.channelTitle
	return {
		id = id,
		title = decodeTitle(snippet.title),
		channel = type(channel) == "string" and decodeTitle(channel) or "",
		channelId = type(snippet.videoOwnerChannelId) == "string" and snippet.videoOwnerChannelId
			or type(snippet.channelId) == "string" and snippet.channelId or nil,
		thumbnail = thumbnailURL(snippet),
		publishedAt = snippet.publishedAt,
	}
end

local function addPlaybackDetails(row, item)
	local details = item.contentDetails
	local seconds = type(details) == "table" and durationSeconds(details.duration) or nil
	row.duration = displayDuration(seconds)
	local stats = type(item.statistics) == "table" and item.statistics or {}
	row.views, row.likes = tonumber(stats.viewCount), tonumber(stats.likeCount)
	VideoFormat.cardMetadata(row, os.date("!*t"))
	local player = type(item.player) == "table" and item.player or {}
	local width, height = tonumber(player.embedWidth), tonumber(player.embedHeight)
	row.isShort = VideoFormat.isShort(seconds, width, height, row.publishedAt)
	row.playerRatio = VideoFormat.playerRatio(width, height)
end

function YouTube:_videos(endpoint, parameters, idField, done, chart)
	local includePlayback = endpoint == "videos"
	local parts = includePlayback and "snippet,contentDetails,player,statistics" or "snippet"
	local snippet = (chart and "categoryId," or "") .. SNIPPET_FIELDS
	local fields = "items(" .. idField .. ",snippet(" .. snippet .. ")"
		.. (includePlayback and "," .. PLAYBACK_FIELDS or "") .. ")"
	return self:_request(endpoint, "part=" .. parts .. "&maxResults=" .. PAGE_SIZE .. parameters .. (includePlayback and PLAYER_BOUNDS or ""), fields, function(items, message)
		if not items then return done(nil, message) end
		local rows, seen = {}, {}
		for _, item in ipairs(items) do
			local id = type(item) == "table" and item.id
			if type(id) == "table" then id = id.videoId end
			local row = videoRow(id, type(item) == "table" and item.snippet)
			if row and not seen[id] and (not chart or item.snippet.categoryId == chart.chart) then
				seen[id] = true
				if chart then row.category = chart.title end
				if includePlayback then addPlaybackDetails(row, item) end
				if not chart or not row.isShort then table.insert(rows, row) end
				if chart and #rows == SHELF_LIMIT then break end
			end
		end
		done(rows)
	end)
end

-- The channels of `ids`, asked fifty at a time as the API allows.
function YouTube:channels(ids, done, early)
	if #ids == 0 then return done({}) end
	local cancelled, cancel, rows = false, nil, {}
	local function batch(offset)
		local current = table.move(ids, offset, math.min(offset + CHANNEL_PAGE_SIZE - 1, #ids), 1, {})
		cancel = self:_request("channels", "part=snippet,contentDetails&id=" .. encode(table.concat(current, ",")),
			"items(id,snippet(title,description,thumbnails(medium(url),default(url))),contentDetails/relatedPlaylists/uploads)",
			function(items, message)
				if cancelled then return end
				if not items then return done(nil, message) end
				for _, item in ipairs(items) do
					local snippet, details = item.snippet, item.contentDetails
					if type(snippet) == "table" and type(snippet.title) == "string" then
						table.insert(rows, {id = item.id, title = decodeTitle(snippet.title),
							description = snippet.description or "", thumbnail = thumbnailURL(snippet),
							uploads = details and details.relatedPlaylists and details.relatedPlaylists.uploads})
					end
				end
				if offset + CHANNEL_PAGE_SIZE > #ids then return done(rows) end
				if early and #rows > 0 then early(table.move(rows, 1, #rows, 1, {})) end
				if not cancelled then batch(offset + CHANNEL_PAGE_SIZE) end
			end)
	end
	batch(1)
	return function() cancelled = true; if cancel then cancel() end end
end

function YouTube:videos(ids, done, early)
	if #ids == 0 then return done({}) end
	local cancelled, cancel, rows = false, nil, {}
	local function batch(offset)
		local current = {}
		for index = offset, math.min(offset + PAGE_SIZE - 1, #ids) do table.insert(current, ids[index]) end
		cancel = self:_videos("videos", "&id=" .. encode(table.concat(current, ",")), "id", function(videos, message)
			if cancelled then return end
			if not videos then return done(nil, message) end
			for _, video in ipairs(videos) do table.insert(rows, video) end
			if offset + PAGE_SIZE > #ids then return done(rows) end
			if early and #rows > 0 then early(table.move(rows, 1, #rows, 1, {})) end
			if not cancelled then batch(offset + PAGE_SIZE) end
		end)
	end
	batch(1)
	return function() cancelled = true; if cancel then cancel() end end
end

function YouTube:uploadPlaylists(channelIDs, done)
	return self:_request("channels", "part=contentDetails&id=" .. encode(table.concat(channelIDs, ",")),
		"items(id,contentDetails/relatedPlaylists/uploads)", function(items, message)
			if not items then return done(nil, message) end
			local byChannel = {}
			for _, item in ipairs(items) do
				local details = type(item) == "table" and item.contentDetails
				local related = type(details) == "table" and details.relatedPlaylists
				local id = type(related) == "table" and related.uploads
				if type(id) == "string" and id ~= "" and type(item.id) == "string" then byChannel[item.id] = id end
			end
			local playlists = {}
			for _, channelID in ipairs(channelIDs) do
				local playlist = byChannel[channelID]
				if playlist then table.insert(playlists, playlist) end
			end
			done(playlists)
		end)
end

function YouTube:uploads(playlistID, done)
	local fields = "items(contentDetails(videoId,videoPublishedAt),snippet(title,channelTitle,channelId,videoOwnerChannelTitle,videoOwnerChannelId,publishedAt,thumbnails(medium(url),default(url))),status/privacyStatus)"
	return self:_request("playlistItems", "part=contentDetails,snippet,status&maxResults=10&playlistId=" .. encode(playlistID),
		fields, function(items, message)
			if not items then return done(nil, message) end
			local rows = {}
			for _, item in ipairs(items) do
				local details = type(item) == "table" and item.contentDetails
				local row = type(details) == "table" and videoRow(details.videoId, item.snippet)
				local status = type(item) == "table" and item.status
				if row and (type(status) ~= "table" or status.privacyStatus ~= "private") then
					row.publishedAt = details.videoPublishedAt or item.snippet.publishedAt or ""
					table.insert(rows, row)
				end
			end
			done(rows)
		end)
end

function YouTube:_search(parameters, done, early)
	local verified = Verified.new(self, done, early)
	local cancelSearch = self:_videos("search", "&type=video" .. parameters, "id/videoId", function(rows, message)
		verified:offer(rows, true, message)
	end)
	return function()
		verified:cancel()
		if cancelSearch then cancelSearch() end
	end
end

function YouTube:search(query, done, early)
	return self:_search("&q=" .. encode(query), done, early)
end

local function shortsOnly(rows)
	local shorts = {}
	for _, row in ipairs(rows) do if row.isShort then table.insert(shorts, row) end end
	return shorts
end

function YouTube:shorts(done, early)
	local since = os.date("!%Y-%m-%dT%H:%M:%SZ", os.time() - 30 * 24 * 60 * 60)
	return self:_search("&q=%23shorts&videoDuration=short&videoEmbeddable=true&order=viewCount&publishedAfter=" .. encode(since),
		function(rows, message)
			if not rows then return done(nil, message) end
			done(shortsOnly(rows))
		end, early and function(rows)
			local shorts = shortsOnly(rows)
			if #shorts > 0 then early(shorts) end
		end)
end

function YouTube:popular(done, early)
	local results, cancels = {}, {}
	local remaining, cancelled, failure = #HOME_CHARTS, false, nil
	for index, chart in ipairs(HOME_CHARTS) do
		cancels[index] = self:_videos("videos", "&chart=mostPopular&videoCategoryId=" .. chart.chart, "id", function(rows, message)
			if cancelled then return end
			results[index] = rows or {}
			failure = failure or message
			remaining = remaining - 1
			if remaining > 0 and (not early or #results[index] == 0) then return end
			local videos = {}
			for i = 1, #HOME_CHARTS do
				for _, video in ipairs(results[i] or {}) do table.insert(videos, video) end
			end
			if remaining > 0 then return early(videos) end
			if #videos == 0 and failure then return done(nil, failure) end
			done(videos, nil, failure)
		end, chart)
	end
	return function()
		cancelled = true
		for _, cancel in pairs(cancels) do cancel() end
	end
end

function YouTube:withPlaybackDetails(rows, done)
	if #rows == 0 then return done(rows) end
	local ids = {}
	for _, row in ipairs(rows) do table.insert(ids, row.id) end
	return self:_request("videos", "part=contentDetails,player,statistics,snippet&id=" .. encode(table.concat(ids, ",")) .. PLAYER_BOUNDS,
		"items(id,snippet(channelTitle,publishedAt)," .. PLAYBACK_FIELDS .. ")", function(items, message)
			if not items then return done(nil, message) end
			local details = {}
			for _, item in ipairs(items) do
				if type(item) == "table" and isVideoID(item.id) then details[item.id] = item end
			end
			local available = {}
			for _, row in ipairs(rows) do
				local item = details[row.id]
				if item then
					local enriched = {}
					for key, value in pairs(row) do enriched[key] = value end
					if type(item.snippet) == "table" then
						enriched.channel = item.snippet.channelTitle or row.channel
						enriched.publishedAt = item.snippet.publishedAt or row.publishedAt
					end
					addPlaybackDetails(enriched, item)
					table.insert(available, enriched)
				end
			end
			done(available)
		end)
end

function YouTube:videoDetails(id, done)
	assert(isVideoID(id), "Invalid YouTube video ID")
	return self:_request("videos", "part=snippet,statistics&id=" .. id,
		"items(snippet(description,publishedAt),statistics(viewCount,likeCount,commentCount))", function(items, message)
			local video = items and items[1]
			if type(video) ~= "table" then return done(nil, message or "Video details are unavailable.") end
			local snippet, stats = video.snippet or {}, video.statistics or {}
			done({
				description = snippet.description or "",
				publishedAt = snippet.publishedAt,
				views = tonumber(stats.viewCount),
				likes = tonumber(stats.likeCount),
				commentCount = tonumber(stats.commentCount),
			})
		end)
end

local COMMENT_FIELDS = "id,snippet(authorDisplayName,authorChannelId(value),textDisplay,publishedAt,likeCount)"

local function commentRow(comment)
	local snippet = type(comment) == "table" and comment.snippet
	if type(snippet) ~= "table" or type(comment.id) ~= "string" or type(snippet.textDisplay) ~= "string" then return end
	local channel = type(snippet.authorChannelId) == "table" and snippet.authorChannelId.value
	local channelId = type(channel) == "string" and #channel <= 128 and channel:match("^[%w_%-]+$") and channel or nil
	return {
		id = comment.id, author = snippet.authorDisplayName or "", channelId = channelId, text = snippet.textDisplay,
		publishedAt = snippet.publishedAt, likes = tonumber(snippet.likeCount) or 0,
	}
end

local function commentParameters(pageToken)
	return "&textFormat=plainText&maxResults=" .. COMMENT_PAGE_SIZE
		.. (pageToken and "&pageToken=" .. encode(pageToken) or "")
end

function YouTube:comments(videoID, order, pageToken, done)
	assert(isVideoID(videoID), "Invalid YouTube video ID")
	assert(order == "relevance" or order == "time", "Invalid comment sort order")
	return self:_request("commentThreads", "part=snippet&videoId=" .. videoID .. "&order=" .. order
		.. commentParameters(pageToken), "nextPageToken,items(snippet(totalReplyCount,topLevelComment(" .. COMMENT_FIELDS .. ")))",
		function(items, message, nextPage, reason)
			if not items then return done(nil, message, nil, reason) end
			local rows = {}
			for _, item in ipairs(items) do
				local snippet = type(item) == "table" and item.snippet
				local row = type(snippet) == "table" and commentRow(snippet.topLevelComment)
				if row then
					row.replyCount = tonumber(snippet.totalReplyCount) or 0
					table.insert(rows, row)
				end
			end
			done(rows, nil, nextPage)
		end)
end

function YouTube:replies(commentID, pageToken, done)
	return self:_request("comments", "part=snippet&parentId=" .. encode(commentID) .. commentParameters(pageToken),
		"nextPageToken,items(" .. COMMENT_FIELDS .. ")", function(items, message, nextPage)
			if not items then return done(nil, message) end
			local rows = {}
			for _, item in ipairs(items) do
				local row = commentRow(item)
				if row then table.insert(rows, row) end
			end
			done(rows, nil, nextPage)
		end)
end

-- Opening a video plays it, as on YouTube.
function YouTube.embed(id)
	assert(isVideoID(id), "Invalid YouTube video ID")
	return "https://www.youtube.com/embed/" .. id .. "?autoplay=1", {Referer = REFERER}
end

function YouTube.watchURL(id)
	assert(isVideoID(id), "Invalid YouTube video ID")
	return "https://www.youtube.com/watch?v=" .. id
end

function YouTube.channelURL(id)
	assert(type(id) == "string" and #id > 0 and #id <= 128 and id:match("^[%w_%-]+$"),
		"Invalid YouTube channel ID")
	return "https://www.youtube.com/channel/" .. id
end

return YouTube
