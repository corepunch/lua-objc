local Subscriptions = {}
Subscriptions.__index = Subscriptions

local PARALLEL_UPLOADS = 12
local PREVIEW_PLAYLISTS = 3
local PREVIEW_SIZE = 18
local FEED_SIZE = 50
local CACHE_SECONDS = 300

local function newestFirst(a, b)
	if a.publishedAt == b.publishedAt then return a.id < b.id end
	return a.publishedAt > b.publishedAt
end

-- `channels()` answers the channel IDs whose uploads make the feed: the
-- account's subscriptions, or the members of one group.
function Subscriptions.new(api, channels)
	return setmetatable({api = api, channels = channels}, Subscriptions)
end

function Subscriptions:_cancel()
	local request = self.request
	self.request = nil
	if not request then return end
	for slot in pairs(request.active) do
		if slot.cancel then slot.cancel() end
	end
end

function Subscriptions:invalidate()
	self.cache = nil
	self:_cancel()
end

function Subscriptions:_fetch(request, start, done)
	if self.request ~= request then return end
	local slot = {}
	request.active[slot] = true
	slot.cancel = start(function(...)
		request.active[slot] = nil
		if self.request == request then done(...) end
	end)
end

function Subscriptions:_finish(request, rows, message, notice)
	self:_cancel()
	if rows then
		self.cache = {rows = rows, notice = notice, time = os.time()}
	else
		local available = self.cache or request.preview
		if available then rows, message, notice = available.rows, nil, "Couldn’t finish updating subscriptions." end
	end
	for listener in pairs(request.listeners) do listener.done(rows, message, notice) end
end

function Subscriptions:_preview(request)
	if (self.cache and #self.cache.rows > 0) or request.previewRequested
		or request.checked < PREVIEW_PLAYLISTS or #request.rows == 0 then return end
	request.previewRequested = true
	table.sort(request.rows, newestFirst)
	local first = table.move(request.rows, 1, math.min(#request.rows, PREVIEW_SIZE), 1, {})
	self:_fetch(request, function(done) return self.api:withPlaybackDetails(first, done) end,
		function(rows)
			if not rows or #rows == 0 then return end
			request.preview = {rows = rows}
			for listener in pairs(request.listeners) do
				if listener.preview then listener.preview(rows) end
			end
		end)
end

function Subscriptions:_loadChannels(request)
	local channels, index = request.channels, 1
	local function nextBatch()
		if index > #channels then
			table.sort(request.rows, newestFirst)
			for i = #request.rows, FEED_SIZE + 1, -1 do table.remove(request.rows, i) end
			if request.failed and #request.rows == 0 then return self:_finish(request, nil, request.failed) end
			local notice = request.failed and "Some subscribed channels could not be loaded."
			return self:_fetch(request, function(done) return self.api:withPlaybackDetails(request.rows, done) end,
				function(rows, detailsMessage) self:_finish(request, rows, detailsMessage, notice) end)
		end
		local batch = {}
		for i = index, math.min(index + 49, #channels) do table.insert(batch, channels[i]) end
		index = index + #batch
		self:_fetch(request, function(done) return self.api:uploadPlaylists(batch, done) end,
			function(playlists, err)
				if not playlists then return self:_finish(request, nil, err) end
				self:_loadUploads(request, playlists, nextBatch)
			end)
	end
	nextBatch()
end

function Subscriptions:_loadUploads(request, playlists, done)
	local nextIndex, running, filling = 1, 0, false
	local function fill()
		if filling or self.request ~= request then return end
		filling = true
		while nextIndex <= #playlists and running < PARALLEL_UPLOADS do
			local playlist = playlists[nextIndex]
			nextIndex, running = nextIndex + 1, running + 1
			self:_fetch(request, function(complete) return self.api:uploads(playlist, complete) end,
				function(rows, message)
					request.failed = request.failed or message
					for _, row in ipairs(rows or {}) do
						if not request.videos[row.id] then
							request.videos[row.id] = true
							table.insert(request.rows, row)
						end
					end
					request.checked = request.checked + 1
					running = running - 1
					if running > 0 or nextIndex <= #playlists then self:_preview(request) end
					fill()
				end)
		end
		filling = false
		if nextIndex > #playlists and running == 0 then done() end
	end
	fill()
end

-- `done(rows, message, notice)`; `preview(rows, notice)` may come first with
-- what is known so far. A feed is its channels' uploads: when the channels
-- differ from those it was made for, what it kept is dropped.
function Subscriptions:load(done, preview)
	local channels = self.channels()
	local key = table.concat(channels, ",")
	if key ~= self.key then
		self:invalidate()
		self.key = key
	end
	local cache = self.cache
	if cache and os.time() - cache.time < CACHE_SECONDS then return done(cache.rows, nil, cache.notice) end
	local request = self.request
	local listener = {done = done, preview = preview}
	if request then
		request.listeners[listener] = true
		local available = request.preview or cache
		if available and #available.rows > 0 and preview then preview(available.rows, available.notice) end
	else
		request = {active = {}, listeners = {[listener] = true}, rows = {}, videos = {}, checked = 0, channels = channels}
		self.request = request
		if cache and #cache.rows > 0 and preview then preview(cache.rows, cache.notice) end
		self:_loadChannels(request)
	end
	return function()
		request.listeners[listener] = nil
		if self.request == request and not next(request.listeners) then self:_cancel() end
	end
end

return Subscriptions
