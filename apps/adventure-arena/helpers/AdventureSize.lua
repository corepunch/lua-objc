local AdventureSize = {}

function AdventureSize.band(roomCount)
	assert(type(roomCount) == "number" and roomCount > 0 and roomCount % 1 == 0,
		"adventure roomCount must be a positive integer")
	if roomCount <= 12 then return "quick" end
	if roomCount <= 20 then return "medium" end
	return "large"
end

local function label(roomCount, resources, kind)
	local key = "adventureSize_" .. AdventureSize.band(roomCount) .. "_" .. kind
	return string.format(assert(resources[key], "missing adventure-size resource " .. key), roomCount)
end

function AdventureSize.compactLabel(roomCount, resources)
	return label(roomCount, resources, "compact")
end

function AdventureSize.detailLabel(roomCount, resources)
	return label(roomCount, resources, "detail")
end

return AdventureSize
