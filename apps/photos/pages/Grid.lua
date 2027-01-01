local Library = require("apps.photos.models.Library")
local Sessions = require("apps.photos.models.Session")
local GridText = require("apps.photos.helpers.GridText")

-- What every page with a grid of photos shares (pages/Files.lua and
-- pages/Similar.lua extend it). `groups` is what the grid shows: a snapshot,
-- because a scan must not move files under the person's finger.
--   picked      ids chosen, as a set; `selected` the files among `groups`
--   change      what the next draw tells the grid: {anchor}, {previous} or {append}
--   removing    a removal is being animated
--   deleting    iOS is asking; its files are already fixed
local Grid = {view = "pages/Grid", toolbar = "layouts/Toolbar", content = {cell = true, header = true}}

function Grid:init()
	self.session = Sessions:current()
	self.removals = self.session.removals
	self.groups, self.picked, self.selected, self.located = {}, {}, {}, {}
end

function Grid:deactivate()
	self.closed = true
	if self.cancelLocate then self.cancelLocate() end
end

-- Follows the session: files deleted elsewhere go at once, other changes to
-- the library wait until the person is done. The page defines `drop(gone)`,
-- `load()` and `frozen()`.
function Grid:sync()
	local session = self.session
	if self.removals ~= session.removals then
		self.removals = session.removals
		-- Newer files wait until the removal has been shown.
		if next(session.gone) then return self:drop(session.gone) end
	end
	if self.revision == session.revision or self.removing or self:frozen() then return end
	if self.grid and self.app.grid:moving(self.grid) then return end
	self.revision = session.revision
	self:load()
end

-- The picks or the groups changed: every cell and heading is drawn again.
function Grid:changed(change)
	self.change = change or self.change or {}
	local files = {}
	for _, group in ipairs(self.source and {self.source} or self.groups) do
		for _, m in ipairs(group) do
			if self.picked[m.id] then files[#files + 1] = m end
		end
	end
	self.selected = files
	if #files > 0 then self.removed = nil end
	self:locate()
end

function Grid:rendered(refs)
	local grid, change, view = refs.grid, self.change, self.app.grid
	local mounted = grid ~= self.grid
	self.grid, self.change = grid, nil
	if not grid then
		self.removing = nil
	elseif mounted then
		view:reload(grid, self.groups, self:anchor())
	elseif change and change.previous then
		self.removing = true
		view:remove(grid, change.previous, self.groups, self.similar)
	elseif change and change.append then
		view:append(grid, self.groups)
	elseif change then
		view:reload(grid, self.groups, change.anchor)
	end
end

function Grid:anchor() end

-- The size of an original says nothing about this iPhone when only iCloud has
-- it. Look up just the files the person picks. Checking a whole library would
-- open every original again on each scan.
function Grid:locate()
	local ids = {}
	for _, m in ipairs(self.selected) do
		if self.located[m.id] == nil then ids[#ids + 1] = m.id end
	end
	if self.cancelLocate then self.cancelLocate() end
	self.cancelLocate = nil
	if #ids == 0 then return end
	self.cancelLocate = self.app.locate(ids, function(located)
		for id, here in pairs(located) do self.located[id] = here end
		if not self.closed then self.app.refresh() end
	end)
end

function Grid:note()
	local t, count = self.app.text.t, #self.selected
	if count == 0 then return self.removed and t("Moved to Recently Deleted. To free up space, empty it in Photos.") or nil end
	local here = {}
	for _, m in ipairs(self.selected) do
		local stored = self.located[m.id]
		if stored == nil then return end
		if stored then here[#here + 1] = m end
	end
	if #here == count then return end
	local stats = Library.summary(here)
	if stats.bytes == 0 then return t("These originals are only in iCloud. Deleting them frees almost no space on this iPhone.") end
	return t("Deleting these frees about %1$@ on this iPhone. The other originals are only in iCloud.", self.app.text.size(stats.bytes))
end

function Grid:cell(section, index)
	local m = self.groups[section][index]
	local picked, data = self.picked[m.id] == true, GridText.cell(self.app.text, m, self.similar)
	data.editing, data.picked = self.selecting or self.similar, picked
	return self.app.grid:render("components/Cell", data), picked
end

-- A heading is drawn by the grid, outside the page's view, so its buttons ask
-- for the page themselves.
function Grid:heading(section, data, toggle, filter)
	data.largeText, data.compact = self.app.grid:largeText(), self.similar and section > 1
	local function action(run)
		return function(...)
			if self.closed or self.deleting then return end
			run(...)
			self.app.refresh()
		end
	end
	data.actions = {toggle = action(toggle), filter = filter and action(filter)}
	return (self.app.grid:render("components/Header", data))
end

function Grid:removeItem()
	local count = #self.selected
	return {id = "remove", identifier = self.similar and "similar.delete", bottom = true,
		label = count == 0 and self.app.text.t("Select Files") or GridText.removeLabel(self.app.text, self.selected, self.similar),
		destructive = true, prominent = count > 0, disabled = count == 0}
end

function Grid:remove()
	if #self.selected > 0 then self.app.remove(self, self.selected) end
end

function Grid:settled()
	if not self.removing then return end
	self.removing = nil
	-- Redraw the counts and selection marks that stayed on screen.
	self:changed()
end

return Grid
