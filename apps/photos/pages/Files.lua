local Routes = require("data.routes")
local Grid = require("apps.photos.pages.Grid")
local Library = require("apps.photos.models.Library")
local Compression = require("apps.photos.helpers.Compression")

-- The files of one group (`rule` in the params names it), largest first.
local Files = Routes.extend(Grid, {})

function Files:init()
	Grid.init(self)
	self.rule, self.order = Library.byID[self.params.rule], "size"
end

-- The order and the files stay put while some are being chosen.
function Files:frozen() return self.selecting end

function Files:load()
	self.groups = {self.session.library:group(self.rule.id, self.order)}
	self:changed()
end

local function without(files, gone)
	local left = {}
	for _, m in ipairs(files) do if not gone[m.id] then left[#left + 1] = m end end
	return left
end

function Files:drop(gone)
	local previous = self.groups
	self.selecting, self.picked, self.removed = false, {}, true
	self.groups = {without(previous[1], gone)}
	self:changed({previous = previous})
end

function Files:data()
	self:sync()
	local t, rule, count = self.app.text.t, self.rule, #self.selected
	local title = rule.gb and t(rule.title, rule.gb) or t(rule.title)
	self.title = title
	local short = self.selecting and t("%1$@ Selected", count) or rule.gb and title or t(rule.short)
	local handlers = {}
	local items = {{id = "select", label = t(self.selecting and "Cancel" or "Select"), disabled = #self.groups[1] == 0}}
	if self.selecting then
		local live = rule.id == "live" or Compression.selection(self.selected)
		items[2] = {id = "copies", bottom = true, label = t(live and "Convert" or "Compress"), disabled = count == 0}
		items[3] = {space = true}
		items[4] = self:removeItem()
	else
		local rows = {}
		for i, order in ipairs(Library.orders) do
			rows[i] = {id = order[1], title = t(order[2]), checked = self.order == order[1]}
			handlers[order[1]] = function() self.order, self.revision = order[1], nil end
		end
		items[2] = {id = "sort", label = t("Sort"), icon = "line.3.horizontal.decrease", menu = {{rows = rows}}}
	end
	return {navigationTitle = self.selecting and short or title, items = items, handlers = handlers, note = self:note(),
		gridTitle = {grid = "grid", text = short, start = 28, distance = self.selecting and 0 or 22}}
end

-- "3 of 40" and the size, or the whole group's when nothing is picked.
function Files:summary(files)
	local text = self.app.text
	local t, subset = text.t, self.selecting and #self.selected > 0
	local stats = Library.summary(subset and self.selected or files)
	local name = not subset and t("Files — %1$@", #files)
		or self.source and t("%1$@ Selected", stats.count) or t("%1$@ of %2$@", stats.count, #files)
	if stats.known == 0 then return name end
	return name .. " · " .. text.size(stats.bytes) .. (stats.known == stats.count and "" or "+")
end

local function allPicked(self, files)
	for _, m in ipairs(files) do if not self.picked[m.id] then return false end end
	return #files > 0
end

function Files:toggleAll(files)
	local picked = not allPicked(self, files) or nil
	self.selecting = true
	for _, m in ipairs(files) do self.picked[m.id] = picked end
	self:changed()
end

function Files:header(section)
	local t, files = self.app.text.t, self.groups[section]
	return self:heading(section, {heading = self.title, name = self:summary(files),
		hint = self.rule.id == "live" and t("Select Live Photos to keep just the key photos, without motion or sound."),
		button = t(allPicked(self, files) and "Deselect All" or "Select All")}, function() self:toggleAll(files) end)
end

function Files:toggle(m)
	self.picked[m.id] = not self.picked[m.id] or nil
	self:changed()
end

function Files:open(section, index)
	if self.deleting then return end
	local m = self.groups[section][index]
	if self.selecting then self:toggle(m) else self.app.openItem(m) end
end

function Files:hold(section, index)
	if self.deleting then return end
	self.selecting = true
	self:toggle(self.groups[section][index])
end

function Files:select()
	self.selecting, self.picked = not self.selecting, {}
	self:changed()
end

function Files:copies() self.app.compress(self.selected) end

-- Choosing from everything what to make smaller. `source` is every file and
-- the grid shows those of one type: 0 all, 1 photos, 2 videos.
local Choose = Routes.extend(Files, {selecting = true, filterIndex = 0})

function Choose:init()
	Grid.init(self)
	self.rule, self.order = Library.byID.all, "size"
end

function Choose:frozen() return #self.selected > 0 end
function Choose:locate() end

-- A type only changes the visible grid. Picks stay in library order, so
-- moving between photos and videos never loses one.
function Choose:filter(index)
	self.filterIndex = index
	local visible = self.source
	if index ~= 0 then
		visible = {}
		for _, m in ipairs(self.source) do
			if (m.video and 2 or 1) == index then visible[#visible + 1] = m end
		end
	end
	self.groups = {visible}
	self:changed()
end

function Choose:setSource(files)
	local video, photo = false, false
	for _, m in ipairs(files) do
		if m.video then video = true else photo = true end
		if video and photo then break end
	end
	self.source, self.mixed = files, video and photo
	self:filter(self.mixed and self.filterIndex or 0)
end

function Choose:load() self:setSource(self.session.library:group("all", self.order)) end

function Choose:drop(gone)
	self.picked = {}
	self:setSource(without(self.source, gone))
end

function Choose:data()
	self:sync()
	local text, count = self.app.text, #self.selected
	local t = text.t
	local items = {{id = "next", label = t("Next") .. (count > 0 and " (" .. text.number(count) .. ")" or ""), disabled = count == 0}}
	if count > 0 then items[2] = {id = "clear", label = t("Deselect All"), icon = "xmark.circle"} end
	return {navigationTitle = t("Choose Files"), items = items}
end

function Choose:header(section)
	local t, files = self.app.text.t, self.groups[section]
	return self:heading(section, {name = self:summary(files), filterIndex = self.filterIndex,
		filters = self.mixed and {t("All"), t("Photos"), t("Videos")},
		hint = t("Select photos and videos to compare smaller copies. Originals stay in Photos."),
		button = t(allPicked(self, files) and "Deselect All" or "Select All")},
		function() self:toggleAll(files) end, function(index) self:filter(index) end)
end

function Choose:clear()
	self.picked = {}
	self:changed()
end

function Choose:next()
	local files = self.selected
	if #files == 1 then self.app.openItem(files[1]) elseif #files > 1 then self.app.compress(files) end
end

return {files = Files, choose = Choose}
