local Library = {}
Library.__index = Library

local DOCUMENT = "video-browser/library.json"
local HISTORY = "video-browser/history.json"

function Library.new(platform)
	return setmetatable({platform = platform}, Library)
end

function Library:load(document)
	local body = self.platform._documentRead(document or DOCUMENT)
	local ok, rows = pcall(self.platform.json_parse, body)
	return ok and type(rows) == "table" and rows or {}
end

function Library:save(rows, document)
	return self.platform._documentWrite(document or DOCUMENT, self.platform._jsonEncode(rows))
end

function Library:loadHistory() return self:load(HISTORY) end
function Library:saveHistory(rows) return self:save(rows, HISTORY) end

local AGREEMENT = "video-browser/agreement.json"
function Library:accepted(version) return self:load(AGREEMENT).version == version end
function Library:accept(version) return self:save({version = version}, AGREEMENT) end

return Library
