local Library = require("apps.photos.models.Library")
local Compression = require("apps.photos.controllers.Compression")
local Dashboard = {}

local function storage(app)
	local t, library, cache = app.t, app.library, app.cache
	local stats = cache or library.stats
	local videos, photos, all = stats.videos, stats.photos, library.stats.all
	local reading = app.opening or library.scanning
	local checked = cache and cache.cached or library.checked
	local total = cache and cache.total or all.count
	local bytes = videos.bytes + photos.bytes
	local function amount(key, summary, group)
		local prefix, suffix = t(key):match("^(.-)%%1%$@(.*)$")
		local text = summary.count == 0 and not reading and t("0 bytes") or "—"
		if summary.bytes > 0 then
			if summary.known and summary.known < summary.count then suffix = "+" .. suffix end
			text = app.size(summary.bytes)
		end
		return {text = prefix .. text .. suffix, bytes = summary.bytes, prefix = prefix, suffix = suffix,
			group = library.stats[group].count > 0 and "category." .. group or nil}
	end
	local status, fraction
	if reading then
		status = app.opening and not cache and t("Opening photos and videos…") or t("Checked %1$@ of %2$@", checked, total)
		fraction = app.opening and not cache and 0 or checked / math.max(1, total)
	else
		status = all.known < all.count and t("No size — %1$@ of %2$@", all.count - all.known, all.count)
			or t("Files in Library — %1$@", all.count)
		fraction = videos.bytes / math.max(1, bytes)
	end
	return {scanning = reading, title = t(reading and "Analyzing Library" or "Total Original Size"),
		status = status, value = bytes > 0 and app.size(bytes) or (reading and t("Calculating…") or all.count == 0 and t("0 bytes") or "—"),
		session = t("Removed this session · %1$@", app.sessionSaved > 0 and app.size(app.sessionSaved) or t("0 bytes")),
		lastChange = app.lastChange, emptyTrash = app.emptyTrash and t("To free up space, empty Recently Deleted in Photos."),
		freeSpace = app.freeSpace and t("Free on iPhone · %1$@", app.size(app.freeSpace)),
		progressDuration = app.opening and 0.28 or (reading and 0.56 or 0),
		track = (reading or all.known == 0) and "#FFFFFF38" or "white",
		fraction = fraction, percent = math.floor(fraction * 100) .. "%",
		bytes = bytes, video = amount("Videos %1$@", videos, "videos"), photo = amount("Photos %1$@", photos, "photos")}
end

local function reveal(ns, view)
	ns.animateLayer(view, "opacity", {fromValue = 0, duration = 0.4, curve = "easeOut"})
	ns.animateLayer(view, "translationY", {fromValue = 10, duration = 0.4, curve = "easeOut"})
end

local function animate(ns, refs, card, completed, showQuick, showGroups)
	ns.animateByteCount(refs.totalBytes, card.bytes, "", "", 0.52)
	ns.animateByteCount(refs.videoBytes, card.video.bytes, card.video.prefix, card.video.suffix, 0.52)
	ns.animateByteCount(refs.photoBytes, card.photo.bytes, card.photo.prefix, card.photo.suffix, 0.52)
	if completed and refs.scanCheck then
		ns.animateLayer(refs.scanCheck, "opacity", {fromValue = 0, duration = 0.48, delay = 0.08})
		ns.animateLayer(refs.scanCheck, "scale", {fromValue = 0.5, duration = 0.48, delay = 0.08, damping = 0.72})
	end
	if showQuick then reveal(ns, refs.highlights) end
	if showGroups then reveal(ns, refs.categories) end
end

function Dashboard.draw(app)
	local t, library, home = app.t, app.library, app.home
	local actions = {}
	local allowed = app.access == "authorized" or app.access == "limited"
	if not allowed then
		local request = app.access == "notDetermined"
		actions.request = function()
			if request then app.photos.authorize(function() app:refresh() end) else app.photos.manage() end
		end
		home:bar("", {}, actions)
		return home:update({t = t, welcome = true, request = request, actions = actions})
	end

	actions.info = function()
		app:alert(t("How We Calculate Size"), t("We count available original file sizes, including Live Photo videos. Categories overlap. iCloud optimization may mean less space is freed on your iPhone.\n\nDuring a check, files aren’t downloaded from iCloud. An internet connection may be needed to view and compress files. Swipe down to refresh."))
	end
	actions.manage = app.photos.manage
	actions.refresh = function() app:refresh() end
	home.dataPending = app.pendingConversion
	if app.pendingConversion then
		actions.resume = function() Compression.resume(app) end
		actions.discard = function()
			if app.savingBatch then return end
			local label = t("Discard Prepared Copies")
			app:confirm(label, t("This removes the temporary copies. Your originals and any copies already saved in Photos will stay there."), label, function()
				if app.savingBatch then return end
				local journal, err = app:liveBatch()
				if not journal then return app:alert(label, err) end
				local ok, message = journal:discard()
				if not ok then return app:alert(label, message) end
				app.pendingConversion = false
				Dashboard.draw(app)
			end)
		end
	end
	local highlights = {}
	for i, item in ipairs(library.highlights) do
		local action = "highlight" .. i
		local size = app.size(item.bytes)
		local kind = t(item.video and "Videos" or "Photos")
		local badge = item.video and app.duration(item.duration) or item.live and t("LIVE") or nil
		highlights[i] = {id = item.id, action = action, size = size, badge = badge, video = item.video,
			label = table.concat({kind, size, app.day(item.date), badge}, ", ")}
		actions[action] = function() Compression.detail(app, item) end
	end
	actions.optimize = function() require("apps.photos.controllers.Grid").choose(app) end
	local sections, menu = {}, {}
	for _, section in ipairs(Library.sections) do
		local rows = {}
		for _, rule in ipairs(section[2]) do
			local stats = library.stats[rule.id]
			if stats.count >= rule.minimum then
				local title = rule.gb and t(rule.title, rule.gb) or t(rule.title)
				local message
				if rule.id == "similar" then
					if not app.results then message = t("Compare Photos")
					elseif app.results.count == 0 then message = t(app.results.skipped > 0 and "Check Again" or "No Matches")
					else stats = app.results end
				end
				local size = stats.known == 0 and t("Size unknown") or app.size(stats.bytes) .. (stats.known < stats.count and "+" or "")
				local id = "category." .. rule.id
				table.insert(rows, {id = id, title = title, icon = rule.symbol, cover = stats.cover.id,
					count = not message and app.number(stats.count), subtitle = message or size})
				actions[id] = function() require("apps.photos.controllers.Grid").open(app, rule) end
			end
		end
		if #rows > 0 then
			local group = {title = t(section[1]), rows = rows}
			if section[1] ~= "Entire Library" then table.insert(sections, group) end
			table.insert(menu, 1, group)
		end
	end
	local items = {{id = "info", icon = "info.circle", label = t("How We Calculate Size")}}
	if #menu > 0 then table.insert(items, {id = "groups", icon = "square.grid.2x2", label = t("Go to Group"), menu = menu}) end
	home:bar(t("Library"), items, actions)
	local card, previous = storage(app), home.refs or {}
	local completed = previous.railSheen and not card.scanning
	local showQuick = #highlights > 0 and not previous.highlights
	local showGroups = #sections > 0 and not previous.categories
	if completed then app.ns.crossDissolve(previous.storageRail, 0.34) end
	local refs = home:update({t = t, actions = actions, sections = sections, card = card, limited = app.access == "limited",
		largeText = app.ns.accessibilityTextSize(), highlights = highlights, pendingConversion = app.pendingConversion,
		hasFiles = #library.items > 0, empty = not card.scanning and #library.items == 0})
	if app.showChange and app.stack[#app.stack] == home then
		app.showChange = nil
		refs.scroll:scrollTo("top", false)
	end
	animate(app.ns, refs, card, completed, showQuick, showGroups)
end

return Dashboard
