local Library = {}
Library.__index = Library

local DOCUMENT = "video-browser/library.json"

function Library.new(platform)
	return setmetatable({platform = platform}, Library)
end

function Library:load()
	local body = self.platform._documentRead(DOCUMENT)
	local ok, rows = pcall(self.platform.json_parse, body)
	return ok and type(rows) == "table" and rows or {}
end

function Library:save(rows)
	return self.platform._documentWrite(DOCUMENT, self.platform._jsonEncode(rows))
end

return Library
