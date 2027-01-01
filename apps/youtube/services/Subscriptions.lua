local Subscriptions = {}
Subscriptions.__index = Subscriptions
local Verified = require("apps.youtube.services.Verified")

local PARALLEL_UPLOADS = 12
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
	if request.verified then request.verified:cancel() end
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
	end
	for listener in pairs(request.listeners) do listener.done(rows, message, notice) end
end

function Subscriptions:_loadChannels(request)
	local channels, index = request.channels, 1
	local function nextBatch()
		if index > #channels then
			request.verified.limit = FEED_SIZE
			return request.verified:offer(request.rows, true, request.failed)
		end
		local batch = {}
		for i = index, math.min(index + 49, #channels) do table.insert(batch, channels[i]) end
		index = index + #batch
		self:_fetch(request, function(done) return self.api:uploadPlaylists(batch, done) end,
			function(playlists, err)
				if not playlists then return request.verified:offer(request.rows, true, err) end
				self:_loadUploads(request, playlists, nextBatch)
			end)
	end
	nextBatch()
end

-- Uploads are only candidates.  Publish them in small, verified batches so a
-- missing/deleted video can never appear in a preview or replace a good cache.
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
					running = running - 1
					-- Keep the newest candidates bounded. Allow a second upload
					-- in case the latest one is a Short or unavailable.
					table.sort(request.rows, newestFirst)
					local counts, kept = {}, 0
					for _, row in ipairs(request.rows) do
						local id = row.channelId
						if not request.distinct or (id and not request.shown[id] and (counts[id] or 0) < 2) then
							if id then counts[id] = (counts[id] or 0) + 1 end
							kept = kept + 1
							request.rows[kept] = row
							if kept == FEED_SIZE * 2 then break end
						end
					end
					for i = #request.rows, kept + 1, -1 do request.rows[i] = nil end
					request.verified:offer(request.rows, false)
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
		local available = request.preview
		if available and #available.rows > 0 and preview then preview(available.rows, available.notice) end
	else
		request = {active = {}, listeners = {[listener] = true}, rows = {}, videos = {}, channels = channels,
			distinct = #channels >= FEED_SIZE, shown = {}}
		request.verified = Verified.new(self.api, function(rows, message, failure)
			self:_finish(request, rows, message, failure and "Some subscribed channels could not be loaded.")
		end, function(rows)
			request.preview = {rows = rows}
			for listener in pairs(request.listeners) do
				if listener.preview then listener.preview(rows) end
			end
		end, PREVIEW_SIZE, function(row)
			if row.isShort then return false end
			if not request.distinct then return true end
			if not row.channelId or request.shown[row.channelId] then return false end
			request.shown[row.channelId] = true
			return true
		end)
		self.request = request
		self:_loadChannels(request)
	end
	return function()
		request.listeners[listener] = nil
		if self.request == request and not next(request.listeners) then self:_cancel() end
	end
end

return Subscriptions
