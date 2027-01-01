local Compression = require("apps.photos.helpers.Compression")

-- The words on the photo grids. `text` is the app's formatters.
local GridText = {}

local function badges(m, t)
	local list = {}
	if m.favorite then table.insert(list, "♥") end
	if m.is4K then table.insert(list, "4K") end
	if m.live then table.insert(list, t("LIVE")) end
	if m.screenRecording then table.insert(list, t("REC")) end
	if m.slowMotion then table.insert(list, t("SLO-MO")) end
	if m.panorama then table.insert(list, t("PANO")) end
	return table.concat(list, " ")
end

-- One file as components/Cell shows it. Shots that are compared show their
-- time and a size precise enough to tell them apart.
function GridText.cell(text, m, comparing)
	local size = comparing and text.compareSize(m.bytes) or text.size(m.bytes)
	local time = comparing and text.time(m.date) or (m.video and text.duration(m.duration) or "")
	local date = text.day(m.date)
	if comparing and time ~= "" then date = date .. ", " .. time end
	return {asset = m.id, size = size, time = time, badges = badges(m, text.t), comparing = comparing,
		label = table.concat({text.t(m.video and "Videos" or "Photos"), date, Compression.details(text, m),
			comparing and text.exactSize(m.bytes) or size}, ", ")}
end

function GridText.removeLabel(text, files, comparing)
	local _, known, bytes = Compression.selection(files)
	local label = text.t("Delete") .. " (" .. text.number(#files) .. ")"
	if known ~= #files then return label end
	return label .. " · " .. (comparing and bytes < 100000000 and text.compareSize or text.size)(bytes)
end

return GridText
