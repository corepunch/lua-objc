local xml = require("ui.xml")

-- The newest uploads of a few channels, from the public feed YouTube keeps
-- for each. A feed spends none of the Data API's quota; it names a video's
-- title, channel and date, not its duration.
local ChannelFeeds = {}
ChannelFeeds.__index = ChannelFeeds

local FEED = "https://www.youtube.com/feeds/videos.xml?channel_id="
local TIMEOUT = 15
local FEED_LIMIT = 8
-- How long a channel's answer stands for the next page that asks, in seconds.
local FRESH = 1800

local function child(node, tag)
	for _, item in ipairs(node.children or {}) do
		if item.kind == "element" and item.tag == tag then return item end
	end
end

local function text(node, tag)
	local element = node and child(node, tag)
	local parts = {}
	for _, item in ipairs(element and element.children or {}) do
		if item.kind == "text" then table.insert(parts, item.value) end
	end
	return table.concat(parts)
end

-- A feed links to a Short at /shorts/.
local function isShort(entry)
	local link = child(entry, "link")
	return link ~= nil and (link.attrs.href or ""):find("/shorts/", 1, true) ~= nil
end

local function videos(body)
	local nodes = xml.parse(body)
	local feed
	for _, node in ipairs(nodes) do if node.tag == "feed" then feed = node; break end end
	if not feed then error("missing feed") end
	local rows, seen = {}, {}
	for _, entry in ipairs(feed.children) do
		if entry.tag == "entry" then
			local id, title = text(entry, "yt:videoId"), text(entry, "title")
			if #id == 11 and id:match("^[%w_%-]+$") and title ~= "" and not seen[id] and not isShort(entry) then
				seen[id] = true
				local author = child(entry, "author")
				local media = child(entry, "media:group")
				local image = media and child(media, "media:thumbnail")
				local thumbnail = image and image.attrs.url or ""
				if not thumbnail:match("^https://") then thumbnail = "" end
				table.insert(rows, {id = id, title = title, channel = text(author, "name"),
					channelId = text(entry, "yt:channelId"), thumbnail = thumbnail,
					publishedAt = text(entry, "published")})
				if #rows == FEED_LIMIT then break end
			end
		end
	end
	return rows
end

function ChannelFeeds.new(http)
	return setmetatable({http = http, answers = {}}, ChannelFeeds)
end

-- `done(rows)` with the videos of `channels`, newest first, once every feed
-- has answered; a feed that fails is left out, and when all do it is
-- `done(nil, message)`. Returns the cancel function.
function ChannelFeeds:load(channels, done, early)
	local pending, combined, succeeded, cancels, stopped = #channels, {}, false, {}, false
	for _, channel in ipairs(channels) do
		local answered = false
		local function finish(rows)
			if rows then
				succeeded = true
				for _, row in ipairs(rows) do table.insert(combined, row) end
			end
			pending = pending - 1
			if pending > 0 and (not early or not rows or #rows == 0) then return end
			if not succeeded then return done(nil, "Couldn’t reach YouTube. Check your connection and try again.") end
			table.sort(combined, function(a, b)
				if a.publishedAt ~= b.publishedAt then return a.publishedAt > b.publishedAt end
				return a.id < b.id
			end)
			if pending > 0 then return early(table.move(combined, 1, #combined, 1, {})) end
			done(combined)
		end
		local known = self.answers[channel]
		if known and os.time() - known.time < FRESH then finish(known.rows) else
		local cancel = self.http({url = FEED .. channel, timeout = TIMEOUT}, function(response)
			if stopped or answered then return end
			answered = true
			if response and response.status == 200 and type(response.body) == "string" then
				local ok, rows = pcall(videos, response.body)
				if ok then
					self.answers[channel] = {rows = rows, time = os.time()}
					return finish(rows)
				end
			end
			finish(nil)
		end)
		if cancel then table.insert(cancels, cancel) end
		end
	end
	return function()
		stopped = true
		for _, cancel in ipairs(cancels) do cancel() end
	end
end

return ChannelFeeds
