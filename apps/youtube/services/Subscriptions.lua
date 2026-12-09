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

function Subscriptions.new(api, account)
	return setmetatable({api = api, account = account}, Subscriptions)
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

function Subscriptions:_preview(request, token)
	if (self.cache and #self.cache.rows > 0) or request.previewRequested
		or request.checked < PREVIEW_PLAYLISTS or #request.rows == 0 then return end
	request.previewRequested = true
	table.sort(request.rows, newestFirst)
	local first = table.move(request.rows, 1, math.min(#request.rows, PREVIEW_SIZE), 1, {})
	self:_fetch(request, function(done) return self.api:withPlaybackDetails(first, done, token) end,
		function(rows)
			local visible = {}
			for _, row in ipairs(rows or {}) do
				if not row.isShort then table.insert(visible, row) end
			end
			if #visible == 0 then return end
			request.preview = {rows = visible}
			for listener in pairs(request.listeners) do
				if listener.preview then listener.preview(visible) end
			end
		end)
end

function Subscriptions:_page(request, token, pageToken)
	self:_fetch(request, function(done) return self.api:subscriptions(token, pageToken, done) end,
		function(channels, message, nextPage)
			if not channels then return self:_finish(request, nil, message) end
			local fresh = {}
			for _, id in ipairs(channels) do
				if not request.channels[id] then
					request.channels[id] = true
					table.insert(fresh, id)
				end
			end
			local function nextBatch()
				table.sort(request.rows, newestFirst)
				for index = #request.rows, FEED_SIZE + 1, -1 do table.remove(request.rows, index) end
				if type(nextPage) == "string" and nextPage ~= "" and not request.pages[nextPage] then
					request.pages[nextPage] = true
					return self:_page(request, token, nextPage)
				end
				if request.failed and #request.rows == 0 then return self:_finish(request, nil, request.failed) end
				local notice = request.failed and "Some subscribed channels could not be loaded."
				self:_fetch(request, function(done) return self.api:withPlaybackDetails(request.rows, done, token) end,
					function(rows, detailsMessage) self:_finish(request, rows, detailsMessage, notice) end)
			end
			if #fresh == 0 then return nextBatch() end
			self:_fetch(request, function(done) return self.api:uploadPlaylists(token, fresh, done) end,
				function(playlists, playlistMessage)
					if not playlists then return self:_finish(request, nil, playlistMessage) end
					self:_loadUploads(request, token, playlists, nextBatch)
				end)
		end)
end

function Subscriptions:_loadUploads(request, token, playlists, done)
	local nextIndex, running, filling = 1, 0, false
	local function fill()
		if filling or self.request ~= request then return end
		filling = true
		while nextIndex <= #playlists and running < PARALLEL_UPLOADS do
			local playlist = playlists[nextIndex]
			nextIndex, running = nextIndex + 1, running + 1
			self:_fetch(request, function(complete) return self.api:uploads(token, playlist, complete) end,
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
					if running > 0 or nextIndex <= #playlists then self:_preview(request, token) end
					fill()
				end)
		end
		filling = false
		if nextIndex > #playlists and running == 0 then done() end
	end
	fill()
end

function Subscriptions:load(done, preview)
	local cache = self.cache
	if cache and os.time() - cache.time < CACHE_SECONDS then return done(cache.rows, nil, cache.notice) end
	local request = self.request
	local listener = {done = done, preview = preview}
	if request then
		request.listeners[listener] = true
		local available = request.preview or cache
		if available and #available.rows > 0 and preview then preview(available.rows, available.notice) end
	else
		request = {active = {}, listeners = {[listener] = true}, rows = {}, channels = {}, pages = {}, videos = {}, checked = 0}
		self.request = request
		if cache and #cache.rows > 0 and preview then preview(cache.rows, cache.notice) end
		self:_fetch(request, function(ready) return self.account:readYouTube(ready) end, function(token, message)
			if not token then return self:_finish(request, nil, message) end
			self:_page(request, token)
		end)
	end
	return function()
		request.listeners[listener] = nil
		if self.request == request and not next(request.listeners) then self:_cancel() end
	end
end

return Subscriptions
