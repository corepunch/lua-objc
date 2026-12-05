local Time = {}

function Time.short(seconds)
	local tenths = math.floor(seconds * 10 + 0.5)
	return string.format("%d:%02d.%d", tenths // 600, tenths // 10 % 60, tenths % 10)
end

return Time
