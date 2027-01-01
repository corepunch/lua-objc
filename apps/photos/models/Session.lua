local Model = require("data.model")
local Library = require("apps.photos.models.Library")
local Compression = require("apps.photos.helpers.Compression")

-- The one row of this launch:
--   access             PhotoKit's answer; nil until it is asked
--   library            the scanned files and their groups (models/Library.lua)
--   opening            access is granted and no complete inventory has arrived
--   cache              the last scan's totals, shown until then
--   similar            figures of the similar shots review, once there is one
--   pendingConversion  a Live Photo conversion waits; nil until looked for
--   freeSpace          bytes iOS reports free
--   saved              net bytes removed from the library since launch
--   change             the last operation: {kind = "kept" | "removed" | "replaced", bytes}
--   unseen             the person has not been shown that change yet
local Sessions, Session = Model:extend("session")

function Sessions:current() return self:find("session") end

function Session:allowed() return self.access == "authorized" or self.access == "limited" end
function Session:reading() return self.opening or self.library.scanning end

-- A scan starts. Another answer from PhotoKit means another library.
function Session:open(access, freeSpace)
	local changed = self.access ~= access
	if changed then self.library = Library.new() end
	self.access, self.freeSpace, self.similar, self.cache = access, freeSpace, nil, nil
	self.opening = self:allowed()
	return changed
end

function Session:scanned(event)
	if event.cached then
		self.cache = event
		return
	end
	self.cache, self.opening = nil, false
	if event.reset then self.library = Library.new() end
	self.library:apply(event)
end

function Session:changed(kind, bytes)
	self.change, self.unseen = {kind = kind, bytes = bytes}, true
	-- A still photo can be larger than its source. Keep the net change
	-- so the session total never overstates the reduction in library size.
	if bytes then self.saved = self.saved + bytes end
end

-- Count only completed PhotoKit transactions. Library scans also include
-- unrelated edits, iCloud downloads and copies whose originals were kept.
function Session:removed(items)
	local stats = Library.summary(items)
	self:changed("removed", stats.known == stats.count and stats.bytes or nil)
end

function Session:replaced(copies)
	local original, compact = Compression.sizes(copies)
	self:changed("replaced", original and original - compact)
end

function Session:keptBoth() self:changed("kept") end

return Sessions
