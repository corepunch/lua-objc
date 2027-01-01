local Library = require("apps.photos.models.Library")
local Sessions = require("apps.photos.models.Session")
local StorageCard = require("apps.photos.helpers.StorageCard")

-- The home screen: what the library holds and where to start. `self.app` is
-- what the root controller hands its pages (Controller:services).
local Home = {view = "pages/Home", toolbar = "layouts/Toolbar"}

function Home:init() self.shown = {} end
function Home:before() self.session = Sessions:current() end

local function highlights(self, handlers)
	local text, rows = self.app.text, {}
	local t = text.t
	for i, item in ipairs(self.session.library.highlights) do
		local action, size = "highlight" .. i, text.size(item.bytes)
		local badge = item.video and text.duration(item.duration) or item.live and t("LIVE") or nil
		rows[i] = {id = item.id, action = action, size = size, badge = badge, video = item.video,
			label = table.concat({t(item.video and "Videos" or "Photos"), size, text.day(item.date), badge}, ", ")}
		handlers[action] = function() self.app.openItem(item) end
	end
	return rows
end

-- One group as a row. Similar shots were not measured until they are
-- compared, and then count what deleting them could free.
local function row(self, rule, stats, handlers)
	local text, session = self.app.text, self.session
	local t, similar = text.t, session.similar
	local id = "category." .. rule.id
	local entry = {id = id, title = t(rule.title), icon = rule.symbol, cover = stats.cover.id, bytes = stats.bytes}
	if rule.id ~= "similar" then
		entry.size = stats.known == 0 and t("Size unknown") or text.size(stats.bytes) .. (stats.known < stats.count and "+" or "")
	elseif not similar then entry.message, entry.bytes = t("Compare Photos"), 0
	elseif similar.count == 0 then entry.message, entry.bytes = t(similar.skipped > 0 and "Check Again" or "No Matches"), 0
	else
		stats, entry.cover, entry.bytes = similar, similar.cover.id, similar.spare
		entry.size = similar.spare > 0 and t("Up to %1$@", text.size(similar.spare)) or t("Size unknown")
	end
	entry.count = not entry.message and text.number(stats.count) or nil
	handlers[id] = function() self.app.push(rule.id == "similar" and "similar" or "files", {rule = rule.id}) end
	return entry
end

-- A section's rows for the menu, and those worth a place on the home screen:
-- the biggest first, without groups under a thousandth of the library. While
-- sizes are still coming in nothing is hidden or moved.
local function rows(self, rules, handlers)
	local library, list, shown = self.session.library, {}, {}
	local settled = not self.session:reading()
	for _, rule in ipairs(rules) do
		local stats = library.stats[rule.id]
		if stats.count >= rule.minimum then
			local entry = row(self, rule, stats, handlers)
			entry.order = #list
			list[#list + 1] = entry
			local minor = stats.known == stats.count and stats.bytes * 1000 < library.stats.all.bytes
			if not settled or rule.id == "similar" or not minor then shown[#shown + 1] = entry end
		end
	end
	if settled then
		table.sort(shown, function(a, b)
			if a.bytes ~= b.bytes then return a.bytes > b.bytes end
			return a.order < b.order
		end)
	end
	return list, shown
end

function Home:data()
	local session, t = self.session, self.app.text.t
	if not session:allowed() then
		self.card = nil
		return {t = t, welcome = true, request = session.access == "notDetermined", navigationTitle = "", items = {}}
	end
	local handlers, sections, menu = {}, {}, {}
	for _, section in ipairs(Library.sections) do
		local list, shown = rows(self, section[2], handlers)
		if #list > 0 then table.insert(menu, 1, {title = t(section[1]), rows = list}) end
		if #shown > 0 and not section.menuOnly then table.insert(sections, {title = t(section[1]), rows = shown}) end
	end
	local items = {{id = "info", icon = "info.circle", label = t("How We Calculate Size")}}
	if #menu > 0 then table.insert(items, {id = "groups", icon = "square.grid.2x2", label = t("Go to Group"), menu = menu}) end
	local files = #session.library.items
	self.card = StorageCard.new(self.app.text, session)
	self.highlights, self.groups = highlights(self, handlers), #sections
	return {t = t, navigationTitle = t("Library"), items = items, handlers = handlers, sections = sections, card = self.card,
		limited = session.access == "limited", largeText = self.app.largeText(), highlights = self.highlights,
		pendingConversion = session.pendingConversion, hasFiles = files > 0, empty = not self.card.scanning and files == 0}
end

-- Each effect plays once, on the draw its subject appears in.
function Home:rendered(refs)
	local card, motion, shown = self.card, self.app.motion, self.shown
	if not card then
		self.shown = {}
		return
	end
	self.shown = {scanning = card.scanning, highlights = #self.highlights > 0, groups = self.groups > 0}
	if not self.session.opening then motion:endRefreshing(refs.scroll) end
	if self.session.unseen then
		self.session.unseen = false
		refs.scroll:scrollTo("top", false)
	end
	motion:count(refs, card)
	if shown.scanning and not card.scanning then motion:completed(refs) end
	if self.shown.highlights and not shown.highlights then motion:reveal(refs.highlights) end
	if self.shown.groups and not shown.groups then motion:reveal(refs.categories) end
end

function Home:request()
	if self.session.access == "notDetermined" then self.app.authorize() else self.app.manageAccess() end
end
function Home:manage() self.app.manageAccess() end
function Home:scan() self.app.scan() end
function Home:optimize() self.app.push("choose") end
function Home:resume() self.app.resumeConversion() end
function Home:discard() self.app.discardConversion() end
function Home:info()
	local t = self.app.text.t
	self.app.alert(t("How We Calculate Size"), t("We count available original file sizes, including Live Photo videos. Categories overlap. iCloud optimization may mean less space is freed on your iPhone.\n\nDuring a check, files aren’t downloaded from iCloud. An internet connection may be needed to view and compress files. Swipe down to refresh."))
end

return {home = Home}
