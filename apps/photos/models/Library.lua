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
local function videosOver(gb, minimum)
	local rule = category("over" .. gb .. "GB", "Videos over %1$@ GB", "film", function(m)
		return m.video and m.bytes and m.bytes > gb * 1000000000
	end, minimum)
	rule.gb = gb
	return rule
end
local function archive(m) return not (m.video or m.screenshot or m.favorite) and m.date end
local function oldScreen(m, d) return m.date and d.now - m.date > 90 * 86400 end
local function shortClip(m, seconds) return m.video and m.duration > 0 and m.duration < seconds end
local function photo(m) return not m.video end
local function video(m) return m.video end

Library.sections = {
	{"Large Files", {
		videosOver(5, 3), videosOver(3, 3), videosOver(1),
		category("mediumVideos", "Videos 100 MB – 1 GB", "film.stack", function(m)
			return m.video and m.bytes and m.bytes >= 100000000 and m.bytes <= 1000000000
		end, 1, "100 MB – 1 GB"),
		category("veryLong", "Videos over 10 min", "clock.fill", function(m) return m.video and m.duration > 600 end, 2, "Videos > 10 min"),
		category("longVideos", "Videos over 1 min", "clock", function(m) return m.video and m.duration > 60 end, 1, "Videos > 1 min"),
		category("largePhotos", "Photos over 10 MB", "photo.stack", function(m) return not m.video and m.bytes and m.bytes > 10000000 end, 1, "Photos > 10 MB"),
	}},
	{"Quick Review", {
		category("similar", "Similar Shots", "photo.stack", function(m) return not (m.video or m.screenshot) and m.date end, 2),
		category("recordings", "Screen Recordings", "record.circle", function(m) return m.video and m.screenRecording end),
		category("oldScreens", "Screenshots over 90 days old", "calendar", function(m,d) return m.screenshot and oldScreen(m,d) end, 1, "Screenshots > 90 d"),
		category("oldRecordings", "Screen recordings over 90 days old", "record.circle.fill", function(m,d)
			return m.video and m.screenRecording and not m.favorite and oldScreen(m,d)
		end, 1, "Recordings > 90 d"),
		category("tinyClips", "Videos under 3 sec", "stopwatch", function(m) return not m.favorite and shortClip(m, 3) end, 3, "Videos < 3 sec"),
		category("clips", "Videos under 10 sec", "timer", function(m) return shortClip(m, 10) end, 1, "Videos < 10 sec"),
	}},
	{"Archive Excluding Favorites", {
		category("archive2", "Photos from 2–3 years ago", "calendar", function(m,d) return archive(m) and m.date <= d.two and m.date > d.three end, 1, "Photos 2–3 years old"),
		category("archive3", "Photos from 3–5 years ago", "calendar", function(m,d) return archive(m) and m.date <= d.three and m.date > d.five end, 1, "Photos 3–5 years old"),
		category("archive5", "Photos 5+ years old", "calendar", function(m,d) return archive(m) and m.date <= d.five end),
		category("archiveVideo", "Videos 2+ years old and 100 MB+", "film", function(m,d)
			return m.video and not m.favorite and m.date and m.date <= d.two and m.bytes and m.bytes >= 100000000
		end, 1, "Videos 2+ years old"),
		category("unchanged", "Photos unchanged for 3+ years", "clock.arrow.circlepath", function(m,d)
			return archive(m) and m.date <= d.three and m.modified and m.modified <= d.three and (not m.added or m.added <= d.three)
		end, 1, "Unchanged"),
	}},
	{"Capture Types", {
		category("ultra", "4K Videos", "4k.tv", function(m) return m.is4K end),
		category("slowMotion", "Slow-motion Videos", "slowmo", function(m) return m.slowMotion end, 1, "Slow-motion"),
		category("live", "Live Photos", "livephoto", function(m) return m.live end),
		category("panoramas", "Panoramas", "pano", function(m) return m.panorama end),
		category("highRes", "Photos 24 MP+", "camera.aperture", function(m) return not m.video and m.width * m.height >= 24000000 end, 1, "Photos ≥ 24 MP"),
		category("screens", "Screenshots", "viewfinder", function(m) return m.screenshot end),
	}},
	{"Entire Library", {
		category("videos", "Videos", "video", video), category("photos", "Photos", "photo", photo),
		category("all", "All Files", "photo.on.rectangle", function() return true end),
	}},
}

Library.rules, Library.byID = {}, {}
for _, section in ipairs(Library.sections) do
	for _, rule in ipairs(section[2]) do
		table.insert(Library.rules, rule)
		Library.byID[rule.id] = rule
	end
end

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
		dates = {now = now, two = yearsAgo(now, 2), three = yearsAgo(now, 3), five = yearsAgo(now, 5)}}, Library)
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
