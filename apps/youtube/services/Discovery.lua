local xml = require("ui.xml")

local Discovery = {}
Discovery.__index = Discovery

local FEED = "https://www.youtube.com/feeds/videos.xml?channel_id="
local TIMEOUT = 15
local FEED_LIMIT = 6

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

local function videos(body, topic)
	local nodes = xml.parse(body)
	local feed
	for _, node in ipairs(nodes) do if node.tag == "feed" then feed = node; break end end
	if not feed then error("missing feed") end
	local rows, seen = {}, {}
	for _, entry in ipairs(feed.children) do
		if entry.tag == "entry" then
			local id, title = text(entry, "yt:videoId"), text(entry, "title")
			if #id == 11 and id:match("^[%w_%-]+$") and title ~= "" and not seen[id] then
				seen[id] = true
				local author = child(entry, "author")
				local media = child(entry, "media:group")
				local image = media and child(media, "media:thumbnail")
				local thumbnail = image and image.attrs.url or ""
				if not thumbnail:match("^https://") then thumbnail = "" end
				table.insert(rows, {id = id, title = title, channel = text(author, "name"),
					channelId = text(entry, "yt:channelId"), thumbnail = thumbnail,
					publishedAt = text(entry, "published"), topic = topic})
				if #rows == FEED_LIMIT then break end
			end
		end
	end
	return rows
end

function Discovery.new(http, topics)
	return setmetatable({http = http, topics = topics}, Discovery)
end

function Discovery:load(done, early)
	local pending, answers, cancels, stopped = #self.topics, {}, {}, false
	if pending == 0 then done({}); return end
	local function collected()
		local combined, succeeded = {}, false
		for i = 1, #self.topics do
			if answers[i] then
				succeeded = true
				for _, row in ipairs(answers[i]) do table.insert(combined, row) end
			end
		end
		return combined, succeeded
	end
	for index, topic in ipairs(self.topics) do
		local answered = false
		local cancel = self.http({url = FEED .. topic.channel, timeout = TIMEOUT}, function(response)
			if stopped or answered then return end
			answered = true
			local ok, rows = false, nil
			if response and response.status == 200 and type(response.body) == "string" then
				ok, rows = pcall(videos, response.body, topic.title)
			end
			answers[index] = ok and rows or false
			pending = pending - 1
			local combined, succeeded = collected()
			if pending ~= 0 then
				if early and #combined > 0 then early(combined) end
				return
			end
			if succeeded then done(combined) else done(nil, "Couldn’t load the suggested videos.") end
		end)
		if cancel then table.insert(cancels, cancel) end
	end
	return function()
		stopped = true
		for _, cancel in ipairs(cancels) do cancel() end
	end
end

return Discovery
