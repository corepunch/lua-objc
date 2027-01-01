-- Only metadata crosses the PhotoKit boundary. An update to the size of one
-- original should never require reclassifying the rest of the library.
local Library = {}
Library.__index = Library

local function yearsAgo(now, years)
	local d = os.date("*t", now)
	d.year, d.isdst = d.year - years, nil
	if d.month == 2 and d.day == 29 and (d.year % 4 ~= 0 or d.year % 100 == 0 and d.year % 400 ~= 0) then d.day = 28 end
	return os.time(d)
end

local function category(id, title, symbol, matches, minimum, short)
	return {id = id, title = title, symbol = symbol, matches = matches, minimum = minimum or 1, short = short or title}
end
local large, short = 100000000, 10
local compress = "Compressing keeps a video and frees part of its space. Select videos, then Compress."
local function video(m) return m.video end
local function camera(m) return m.video and not m.screenRecording end
local function isLarge(m) return (m.bytes or 0) >= large end
local function isShort(m) return m.duration > 0 and m.duration < short end

-- The groups in plain words. A file is in at most one group of the first two
-- sections, apart from Similar Shots, so their sizes can be compared and
-- added. `hint` is shown above the files. A `menuOnly` section is not on the
-- home screen.
Library.sections = {
	{"Where Your Space Goes", {
		category("largeVideos", "Large Videos", "film.stack", function(m) return camera(m) and isLarge(m) end),
		category("everydayVideos", "Everyday Videos", "video", function(m) return camera(m) and not isLarge(m) and not isShort(m) end),
		category("clips", "Short Clips", "timer", function(m) return camera(m) and not isLarge(m) and isShort(m) end),
		category("olderPhotos", "Photos over 2 Years Old", "calendar", function(m, d)
			return not (m.video or m.screenshot or m.live or m.favorite) and m.date and m.date <= d.two
		end, 1, "Photos > 2 Years"),
		category("live", "Live Photos", "livephoto", function(m) return m.live end),
	}},
	{"Quick Clean-Up", {
		category("recordings", "Screen Recordings", "record.circle", function(m) return m.video and m.screenRecording end),
		category("screens", "Screenshots", "viewfinder", function(m) return m.screenshot end),
		category("similar", "Similar Shots", "photo.stack", function(m) return not (m.video or m.screenshot) and m.date end, 2),
	}},
	{"More Types", {
		category("ultra", "4K Videos", "4k.tv", function(m) return m.is4K end),
		category("slowMotion", "Slow-motion Videos", "slowmo", function(m) return m.slowMotion end, 1, "Slow-motion"),
		category("panoramas", "Panoramas", "pano", function(m) return m.panorama end),
	}, menuOnly = true},
	{"Entire Library", {
		category("videos", "Videos", "video", video), category("photos", "Photos", "photo", function(m) return not m.video end),
		category("all", "All Files", "photo.on.rectangle", function() return true end),
	}, menuOnly = true},
}

Library.rules, Library.byID = {}, {}
for _, section in ipairs(Library.sections) do
	for _, rule in ipairs(section[2]) do
		table.insert(Library.rules, rule)
		Library.byID[rule.id] = rule
	end
end
for _, id in ipairs({"largeVideos", "everydayVideos", "clips"}) do Library.byID[id].hint = compress end
Library.byID.olderPhotos.hint = "Favorites, Live Photos and screenshots are not included."
Library.byID.live.hint = "Select Live Photos to keep just the key photos, without motion or sound."

Library.orders = {{"size", "Largest First"}, {"newest", "Newest First"}, {"oldest", "Oldest First"}, {"duration", "By Duration"}}
local function before(a, b, order)
	if order == "size" then
		if a.bytes ~= b.bytes then return (a.bytes or -1) > (b.bytes or -1) end
		if a.priority ~= b.priority then return a.priority > b.priority end
	elseif order == "duration" then
		if a.duration ~= b.duration then return a.duration > b.duration end
	elseif a.date ~= b.date then
		if order == "newest" then return (a.date or -math.huge) > (b.date or -math.huge) end
		return (a.date or math.huge) < (b.date or math.huge)
	end
	return a.id < b.id
end

-- Only rank the three visible suggestions. Sorting the whole library on each
-- measurement would make the first scan increasingly expensive.
local function consider(top, m)
	if m.favorite or (m.bytes or 0) <= 0 then return end
	for i = 1, 3 do
		if not top[i] or before(m, top[i], "size") then
			table.insert(top, i, m)
			top[4] = nil
			return
		end
	end
end

local function summary() return {count = 0, known = 0, bytes = 0} end
local function add(stats, m, delta)
	stats.count = stats.count + delta
	if m.bytes then
		stats.known = stats.known + delta
		stats.bytes = stats.bytes + delta * m.bytes
	end
end
function Library.summary(items, s)
	s = s or summary()
	for _, m in ipairs(items) do add(s, m, 1) end
	return s
end

function Library.new(now)
	now = now or os.time()
	local self = setmetatable({stats = {}, items = {}, lookup = {}, highlights = {}, checked = 0, scanning = true,
		dates = {now = now, two = yearsAgo(now, 2)}}, Library)
	for _, rule in ipairs(self.rules) do self.stats[rule.id] = summary() end
	return self
end

function Library:apply(event)
	local refill = false
	for _, m in ipairs(event.items or {}) do
		local index = self.lookup[m.id] or (#self.items + 1)
		local old = self.items[index]
		if old then
			for i, candidate in ipairs(self.highlights) do
				if candidate == old then
					table.remove(self.highlights, i)
					refill = true
					break
				end
			end
		end
		m.priority = m.width * m.height * (m.video and math.max(1, m.duration) or 1)
		m.is4K = m.video and math.max(m.width,m.height) >= 3840 and math.min(m.width,m.height) >= 2160
		self.lookup[m.id], self.items[index] = index, m
		for _, rule in ipairs(self.rules) do
			local stats = self.stats[rule.id]
			if old and rule.matches(old, self.dates) then add(stats, old, -1) end
			if rule.matches(m, self.dates) then
				add(stats, m, 1)
				if not stats.first or index < stats.first then stats.first = index end
			end
		end
		if not refill then consider(self.highlights, m) end
	end
	if refill then
		self.highlights = {}
		for _, m in ipairs(self.items) do consider(self.highlights, m) end
	end
	self.checked, self.scanning = event.checked or 0, not event.done
	-- Cover order is deterministic even when measurements finish out of order.
	local used = {}
	for _, rule in ipairs(self.rules) do
		local s = self.stats[rule.id]
		s.cover = nil
		if s.count > 0 then
			while not rule.matches(self.items[s.first], self.dates) do s.first = s.first + 1 end
			for i = s.first, #self.items do
				if not used[i] and rule.matches(self.items[i], self.dates) then
					s.cover, used[i] = self.items[i], true
					break
				end
			end
			if not s.cover then s.cover = self.items[s.first] end
		else
			s.first = nil
		end
	end
end

function Library:group(id, order)
	local result, rule = {}, self.byID[id]
	for _, m in ipairs(self.items) do
		if rule.matches(m, self.dates) then result[#result + 1] = m end
	end
	if order then table.sort(result, function(a, b) return before(a,b,order) end) end
	return result
end

function Library:get(id) return self.items[self.lookup[id]] end

function Library:similarShot(original)
	local m = self:get(original.id)
	if m and self.byID.similar.matches(m) and m.modified == original.modified and m.date == original.date then
		return m
	end
end

return Library
