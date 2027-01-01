local CommentAge = require("apps.youtube.helpers.CommentAge")
local VideoFormat = {}

function VideoFormat.compactCount(value)
	local divisor, suffix = 1, ""
	if value >= 1e9 then divisor, suffix = 1e9, "B"
	elseif value >= 1e6 then divisor, suffix = 1e6, "M"
	elseif value >= 1e3 then divisor, suffix = 1e3, "K"
	else return tostring(value) end
	local scaled = value / divisor
	return (scaled < 10 and ("%.1f"):format(scaled):gsub("%.0$", "") or math.floor(scaled)) .. suffix
end

function VideoFormat.cardMetadata(row, today)
	local age = CommentAge.label(row.publishedAt, today, true)
	local views = row.views and VideoFormat.compactCount(row.views)
	row.cardStats = views and age and (views .. " · " .. age) or views or age
	row.cardDescription = (row.views and (", " .. row.views .. (row.views == 1 and " view" or " views")) or "")
		.. (age and (", " .. CommentAge.label(row.publishedAt, today)) or "")
	row.likeProgress = nil
	if row.views and row.views > 0 and row.likes and row.likes >= 0 then
		local ratio = row.likes / row.views
		-- Half width at five likes per hundred views, without clipping higher rates.
		row.likeProgress = ratio / (ratio + 0.05)
		row.cardDescription = row.cardDescription .. (", %d likes (%.2f%% of views)"):format(row.likes, ratio * 100)
	end
end

-- Local documents store raw counts and timestamps, never relative labels.
function VideoFormat.localCards(rows)
	local today = os.date("!*t")
	for _, row in ipairs(rows) do VideoFormat.cardMetadata(row, today) end
	return rows
end

local SUGGESTION_LIMIT = 12

-- Embed dimensions are rounded to whole pixels. Only 4:3 needs a taller
-- landscape player; the template supplies the default for other formats.
function VideoFormat.playerRatio(width, height)
	if width and height and height > 0 and math.abs(width / height - 4 / 3) < 0.01 then
		return 4 / 3
	end
end

-- The public API has no Shorts flag. Use YouTube's published duration and
-- aspect-ratio rules; missing dimensions must not hide a normal video.
function VideoFormat.isShort(seconds, width, height, publishedAt)
	if not seconds or seconds <= 0 or not width or not height or width <= 0 or height <= 0 then return nil end
	if width > height or seconds > 180 then return false end
	if seconds <= 60 then return true end
	return type(publishedAt) == "string" and publishedAt:sub(1, 10) >= "2024-10-15"
end

function VideoFormat.regular(rows)
	if not rows then return nil end
	local result = {}
	for _, row in ipairs(rows) do if not row.isShort then table.insert(result, row) end end
	return result
end

-- The Shorts on either side of `id` in `rows`; nil when it has neither.
function VideoFormat.shortPager(rows, id)
	local previous, found
	for _, row in ipairs(rows) do
		if row.isShort then
			if found then return {previous = previous, next = row} end
			if row.id == id then found = true else previous = row end
		end
	end
	if found and previous then return {previous = previous} end
end

-- What to watch after `id`: the other regular videos of the list it was
-- opened from.
function VideoFormat.suggestions(rows, id)
	local result = {}
	for _, row in ipairs(rows) do
		if row.id ~= id and not row.isShort then table.insert(result, row) end
		if #result == SUGGESTION_LIMIT then break end
	end
	return result
end

return VideoFormat
