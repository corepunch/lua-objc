-- The storage card on the home screen. `text` is the app's formatters and
-- `session` the row it describes (models/Session.lua).
local StorageCard = {}

local function amount(text, session, key, summary, group)
	local t = text.t
	local prefix, suffix = t(key):match("^(.-)%%1%$@(.*)$")
	local value = summary.count == 0 and not session:reading() and t("0 bytes") or "—"
	if summary.bytes > 0 then
		if summary.known and summary.known < summary.count then suffix = "+" .. suffix end
		value = text.size(summary.bytes)
	end
	return {text = prefix .. value .. suffix, bytes = summary.bytes, prefix = prefix, suffix = suffix,
		group = session.library.stats[group].count > 0 and "category." .. group or nil}
end

local changes = {kept = "Both versions are still in Photos.", removed = "Moved to Recently Deleted", replaced = "Originals replaced"}

function StorageCard.change(text, change)
	if not change then return end
	local line, bytes = text.t(changes[change.kind]), change.bytes
	if not bytes or bytes <= 0 then return line end
	return line .. " · " .. (change.kind == "replaced" and text.t("%1$@ saved", text.size(bytes)) or text.size(bytes))
end

function StorageCard.new(text, session)
	local t, library, cache = text.t, session.library, session.cache
	local stats = cache or library.stats
	local videos, photos, all = stats.videos, stats.photos, library.stats.all
	local reading, change = session:reading(), session.change
	local checked = cache and cache.cached or library.checked
	local total = cache and cache.total or all.count
	local bytes = videos.bytes + photos.bytes
	local unread = session.opening and not cache
	local status, fraction
	if reading then
		status = unread and t("Opening photos and videos…") or t("Checked %1$@ of %2$@", checked, total)
		fraction = unread and 0 or checked / math.max(1, total)
	else
		status = all.known < all.count and t("No size — %1$@ of %2$@", all.count - all.known, all.count)
			or t("Files in Library — %1$@", all.count)
		fraction = videos.bytes / math.max(1, bytes)
	end
	return {scanning = reading, title = t(reading and "Analyzing Library" or "Total Original Size"),
		status = status, value = bytes > 0 and text.size(bytes) or (reading and t("Calculating…") or all.count == 0 and t("0 bytes") or "—"),
		session = t("Removed this session · %1$@", session.saved > 0 and text.size(session.saved) or t("0 bytes")),
		lastChange = StorageCard.change(text, change),
		emptyTrash = change and change.kind ~= "kept" and t("To free up space, empty Recently Deleted in Photos."),
		freeSpace = session.freeSpace and t("Free on iPhone · %1$@", text.size(session.freeSpace)),
		progressDuration = session.opening and 0.28 or (reading and 0.56 or 0),
		track = (reading or all.known == 0) and "#FFFFFF38" or "white",
		fraction = fraction, percent = math.floor(fraction * 100) .. "%",
		bytes = bytes, video = amount(text, session, "Videos %1$@", videos, "videos"),
		photo = amount(text, session, "Photos %1$@", photos, "photos")}
end

return StorageCard
