local YouTube = {}
YouTube.__index = YouTube

local API = "https://www.googleapis.com/youtube/v3/"
local SNIPPET_FIELDS = "snippet(title,channelTitle,thumbnails(medium(url),default(url)))"
local PLAYBACK_FIELDS = "contentDetails(duration),player(embedWidth,embedHeight)"
local PLAYER_MAX_WIDTH = "&maxWidth=640"
local PAGE_SIZE = 25
local COMMENT_PAGE_SIZE = 20
local TIMEOUT = 15
local SHORT_MAX_SECONDS = 180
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

function YouTube.new(http, parseJSON, apiKey)
	return setmetatable({http = http, parseJSON = parseJSON, apiKey = apiKey}, YouTube)
end

function YouTube:_request(endpoint, parameters, fields, done, accessToken)
	if not accessToken and (not self.apiKey or self.apiKey == "") then
		done(nil, "Configure a YouTube Data API key or set YOUTUBE_API_KEY, then reopen Video Browser.")
		return
	end
	local url = API .. endpoint .. "?" .. parameters .. "&fields=" .. encode(fields)
	local headers = accessToken and {Authorization = "Bearer " .. accessToken} or {["X-Goog-Api-Key"] = self.apiKey}
	return self.http({url = url, headers = headers, timeout = TIMEOUT}, function(response)
		if not response then
			return done(nil, "Couldn’t reach YouTube. Check your connection and try again.")
		end
		local ok, data = pcall(self.parseJSON, response.body)
		if response.status ~= 200 then
			local details = ok and type(data) == "table" and type(data.error) == "table" and data.error.errors
			local reason = type(details) == "table" and type(details[1]) == "table" and details[1].reason
			if reason == "commentsDisabled" then
				return done(nil, "Comments are turned off for this video.", nil, reason)
			end
			if reason == "quotaExceeded" or reason == "dailyLimitExceeded" or response.status == 429 then
				return done(nil, "The YouTube Data API quota is exhausted. Try again later.")
			end
			if response.status == 400 or response.status == 401 or response.status == 403 then
				return done(nil, accessToken and "YouTube declined access. Reconnect your YouTube account and try again."
					or "YouTube declined the request. Check the API key and enable YouTube Data API v3.")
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
		thumbnail = thumbnailURL(snippet),
	}
end

local function addPlaybackDetails(row, item)
	local details, player = item.contentDetails, item.player
	local seconds = type(details) == "table" and durationSeconds(details.duration) or nil
	local width = type(player) == "table" and tonumber(player.embedWidth) or nil
	local height = type(player) == "table" and tonumber(player.embedHeight) or nil
	row.duration = displayDuration(seconds)
	-- The public API provides embed dimensions but no Shorts flag. Exclude short
	-- square and portrait videos, and short videos whose aspect ratio is unknown.
	row.isShort = seconds and seconds > 0 and seconds <= SHORT_MAX_SECONDS
		and (not width or not height or width <= 0 or height <= 0 or width <= height) or nil
end

function YouTube:_videos(endpoint, parameters, idField, done)
	local includePlayback = endpoint == "videos"
	local parts = includePlayback and "snippet,contentDetails,player" or "snippet"
	local fields = "items(" .. idField .. "," .. SNIPPET_FIELDS
		.. (includePlayback and "," .. PLAYBACK_FIELDS or "") .. ")"
	return self:_request(endpoint, "part=" .. parts .. "&maxResults=" .. PAGE_SIZE .. parameters, fields, function(items, message)
		if not items then return done(nil, message) end
		local rows, seen = {}, {}
		for _, item in ipairs(items) do
			local id = type(item) == "table" and item.id
			if type(id) == "table" then id = id.videoId end
			local row = videoRow(id, type(item) == "table" and item.snippet)
			if row and not seen[id] then
				seen[id] = true
				if includePlayback then addPlaybackDetails(row, item) end
				table.insert(rows, row)
			end
		end
		done(rows)
	end)
end

function YouTube:channel(accessToken, done)
	return self:_request("channels", "part=snippet&mine=true", "items(id,snippet(title,thumbnails(medium(url),default(url))))",
		function(rows)
			local channel = rows and rows[1]
			local snippet = type(channel) == "table" and channel.snippet
			if type(snippet) ~= "table" or type(snippet.title) ~= "string" then return done(nil) end
			local picture = thumbnailURL(snippet)
			done({name = decodeTitle(snippet.title), picture = picture ~= "" and picture or nil, channel = true})
		end, accessToken)
end

function YouTube:subscriptions(accessToken, pageToken, done)
	local params = "part=snippet&mine=true&maxResults=50&order=unread"
	if pageToken then params = params .. "&pageToken=" .. encode(pageToken) end
	return self:_request("subscriptions", params, "nextPageToken,items(snippet(resourceId/channelId))",
		function(items, message, nextPage)
			if not items then return done(nil, message) end
			local channels = {}
			for _, item in ipairs(items) do
				local snippet = type(item) == "table" and item.snippet
				local resource = type(snippet) == "table" and snippet.resourceId
				local id = type(resource) == "table" and resource.channelId
				if type(id) == "string" and id ~= "" then table.insert(channels, id) end
			end
			done(channels, nil, nextPage)
		end, accessToken)
end

function YouTube:uploadPlaylists(accessToken, channelIDs, done)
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
		end, accessToken)
end

function YouTube:uploads(accessToken, playlistID, done)
	local fields = "items(contentDetails(videoId,videoPublishedAt),snippet(title,channelTitle,videoOwnerChannelTitle,publishedAt,thumbnails(medium(url),default(url))),status/privacyStatus)"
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
		end, accessToken)
end

function YouTube:search(query, done)
	local cancelled, cancelDetails
	local cancelSearch = self:_videos("search", "&type=video&q=" .. encode(query), "id/videoId", function(rows, message)
		if cancelled then return end
		if not rows then return done(nil, message) end
		cancelDetails = self:withPlaybackDetails(rows, function(...)
			if not cancelled then done(...) end
		end)
	end)
	return function()
		cancelled = true
		if cancelDetails then cancelDetails() elseif cancelSearch then cancelSearch() end
	end
end

function YouTube:popular(done)
	return self:_videos("videos", "&chart=mostPopular" .. PLAYER_MAX_WIDTH, "id", done)
end

function YouTube:withPlaybackDetails(rows, done, accessToken)
	if #rows == 0 then return done(rows) end
	local ids = {}
	for _, row in ipairs(rows) do table.insert(ids, row.id) end
	return self:_request("videos", "part=contentDetails,player&id=" .. encode(table.concat(ids, ",")) .. PLAYER_MAX_WIDTH,
		"items(id," .. PLAYBACK_FIELDS .. ")", function(items, message)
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
					addPlaybackDetails(enriched, item)
					table.insert(available, enriched)
				end
			end
			done(available)
		end, accessToken)
end

function YouTube:durations(rows, done)
	local ids = {}
	for _, row in ipairs(rows) do
		if isVideoID(row.id) then table.insert(ids, row.id) end
	end
	if #ids == 0 then return done({}) end
	return self:_request("videos", "part=contentDetails&id=" .. encode(table.concat(ids, ",")),
		"items(id,contentDetails(duration))", function(items)
			local durations = {}
			for _, item in ipairs(items or {}) do
				if type(item) == "table" and isVideoID(item.id) and type(item.contentDetails) == "table" then
					durations[item.id] = displayDuration(durationSeconds(item.contentDetails.duration))
				end
			end
			done(durations)
		end)
end

function YouTube:videoDetails(id, done)
	assert(isVideoID(id), "Invalid YouTube video ID")
	return self:_request("videos", "part=snippet,statistics&id=" .. id,
		"items(snippet(description,publishedAt),statistics(viewCount,commentCount))", function(items, message)
			local video = items and items[1]
			if type(video) ~= "table" then return done(nil, message or "Video details are unavailable.") end
			local snippet, stats = video.snippet or {}, video.statistics or {}
			done({
				description = snippet.description or "",
				publishedAt = snippet.publishedAt,
				views = tonumber(stats.viewCount),
				commentCount = tonumber(stats.commentCount),
			})
		end)
end

local COMMENT_FIELDS = "id,snippet(authorDisplayName,textDisplay,publishedAt,likeCount)"

local function commentRow(comment)
	local snippet = type(comment) == "table" and comment.snippet
	if type(snippet) ~= "table" or type(comment.id) ~= "string" or type(snippet.textDisplay) ~= "string" then return end
	return {
		id = comment.id, author = snippet.authorDisplayName or "", text = snippet.textDisplay,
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

function YouTube.embed(id, options)
	assert(isVideoID(id), "Invalid YouTube video ID")
	local url = "https://www.youtube.com/embed/" .. id
		.. "?enablejsapi=1&origin=" .. encode(REFERER)
		.. "&controls=" .. (options.standard and "1" or "0")
		.. "&autoplay=" .. (options.autoplay and "1" or "0")
	if options.start and options.start >= 1 then url = url .. "&start=" .. math.floor(options.start) end
	return url, REFERER
end

function YouTube.watchURL(id)
	assert(isVideoID(id), "Invalid YouTube video ID")
	return "https://www.youtube.com/watch?v=" .. id
end

return YouTube
