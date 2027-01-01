local CommentAge = {}

-- UTC calendar dates keep the age independent of the Mac's time zone and DST.
local function ordinal(year, month, day)
	if month < 3 then year, month = year - 1, month + 12 end
	return year * 365 + year // 4 - year // 100 + year // 400
		+ (153 * (month - 3) + 2) // 5 + day
end

function CommentAge.label(timestamp, today, compact)
	if type(timestamp) ~= "string" then return nil end
	local year, month, day = timestamp:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)")
	year, month, day = tonumber(year), tonumber(month), tonumber(day)
	if not year or month < 1 or month > 12 or day < 1 or day > 31 then return nil end
	local days = ordinal(today.year, today.month, today.day) - ordinal(year, month, day)
	if days <= 0 then return "Today" end
	local months = (today.year - year) * 12 + today.month - month
	if today.day < day then months = months - 1 end
	local count, unit = days, "day"
	if months >= 12 then count, unit = months // 12, "year"
	elseif months >= 1 then count, unit = months, "month" end
	if compact then
		if unit == "day" and days >= 7 then return days // 7 .. "w ago" end
		return count .. (unit == "month" and "mo" or unit:sub(1, 1)) .. " ago"
	end
	return count .. " " .. unit .. (count == 1 and "" or "s") .. " ago"
end

return CommentAge
