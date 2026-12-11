local VideoFormat = {}

local SUGGESTION_LIMIT = 12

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
