local xml = require("ui.xml")
local Library = require("apps.photos.models.Library")
local Details = require("apps.photos.models.Compression")
local Compression = require("apps.photos.controllers.Compression")
local delete = require("apps.photos.controllers.Deletion")
local Dashboard = require("apps.photos.controllers.Dashboard")
local Grid = {}
Grid.__index = Grid
local views = "apps/photos/views/"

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

function Grid:cell(section, index)
	local app, m = self.app, self.groups[section][index]
	local size = self.similar and app.compareSize(m.bytes) or app.size(m.bytes)
	local time = self.similar and app.time(m.date) or (m.video and app.duration(m.duration) or "")
	local date = app.day(m.date)
	if self.similar and time ~= "" then date = date .. ", " .. time end
	local view = xml.renderFile(views .. "Cell.etlua", {asset = m.id, size = size, time = time, badges = badges(m, app.t),
		editing = self.selecting or self.similar, picked = self.picked[m.id], comparing = self.similar,
		label = table.concat({app.t(m.video and "Videos" or "Photos"), date, Details.details(app, m),
			self.similar and app.exactSize(m.bytes) or size}, ", ")}, app.ns)
	return view, self.picked[m.id] == true
end

-- A type filter only changes the visible grid. Keep the user's picks in
-- library order so moving between Photos and Videos never loses a selection.
function Grid:filter(index)
	self.filterIndex = index
	local visible = self.source
	if index ~= 0 then
		visible = {}
		for _, m in ipairs(self.source) do
			if (m.video and 2 or 1) == index then visible[#visible + 1] = m end
		end
	end
	self.groups = {visible}
end

function Grid:header(section)
	local app, group = self.app, self.groups[section]
	local t, count = app.t, #group
	local name, button, hint, action, filters
	if self.review then
		name = t("Review Selection Before Deleting")
	elseif self.similar then
		name, button = app.date(group[1].date), t("Compare")
		if section == 1 then hint = t("Tap photos to select them for deletion.") end
		action = function() self:compare(section, 1) end
	else
		local subset = self.selecting and #self.selected > 0
		local summary = Library.summary(subset and self.selected or group)
		name = subset and t("%1$@ of %2$@", summary.count, count) or t("Files — %1$@", count)
		if self.picking then
			if subset then name = t("%1$@ Selected", summary.count) end
			hint = t("Select photos and videos to compare smaller copies. Originals stay in Photos.")
			if self.mixed then filters = {t("All"), t("Photos"), t("Videos")} end
		end
		if summary.known > 0 then name = name .. " · " .. app.size(summary.bytes) .. (summary.known == summary.count and "" or "+") end
		local all = count > 0
		for _, m in ipairs(group) do
			if not self.picked[m.id] then all = false; break end
		end
		button = t(all and "Deselect All" or "Select All")
		if self.rule.id == "live" then hint = t("Select Live Photos to keep just the key photos, without motion or sound.") end
		action = function()
			self.selecting = true
			for _, m in ipairs(group) do self.picked[m.id] = not all or nil end
			self:reload()
		end
	end
	return xml.renderFile(views .. "Header.etlua", {heading = not self.review and not self.picking and section == 1 and self.title,
		name = name, hint = hint, button = button, filters = filters, filterIndex = self.filterIndex,
		largeText = app.ns.accessibilityTextSize(),
		actions = {toggle = action, filter = function(index)
			if not self.closed then self:filter(index); self:reload() end
		end}}, app.ns)
end

function Grid:collect()
	local files = {}
	for _, group in ipairs(self.picking and {self.source} or self.groups) do
		for _, m in ipairs(group) do
			if self.review or self.picked[m.id] then files[#files + 1] = m end
		end
	end
	self.selected = files
end

function Grid:bar()
	local app, files = self.app, self.selected
	local t, items, actions = app.t, {}, {}
	local count = #files
	local title = self.review and t("To Delete") or self.selecting and t("%1$@ Selected", count) or self.short
	if self.picking then
		local nextLabel = t("Next") .. (count > 0 and " (" .. app.number(count) .. ")" or "")
		items[1] = {id = "next", label = nextLabel, disabled = count == 0}
		actions.next = function()
			if self.closed or #files == 0 then return end
			if #files == 1 then Compression.detail(app, files[1]) else Compression.batch(app, files) end
		end
		if count > 0 then
			items[2] = {id = "clear", label = t("Deselect All"), icon = "xmark.circle"}
			actions.clear = function() self.picked = {}; self:reload() end
		end
		self.screen:bar(self.title, items, actions)
		return
	end
	if not self.review then
		if not self.similar then
			items[1] = {id = "select", label = t(self.selecting and "Cancel" or "Select"), disabled = #self.groups[1] == 0}
			actions.select = function()
				self.selecting, self.picked = not self.selecting, {}
				if self.selecting then self:reload() else self:refresh() end
			end
			if not self.selecting then
				local entries = {}
				for _, order in ipairs(Library.orders) do
					entries[#entries + 1] = {id = order[1], title = t(order[2]), checked = self.order == order[1]}
					actions[order[1]] = function() self.order = order[1]; self:refresh() end
				end
				items[2] = {id = "sort", label = t("Sort"), icon = "line.3.horizontal.decrease", menu = {{rows = entries}}}
			end
		elseif count > 0 then
			items[1] = {id = "clear", label = t("Deselect All")}
			actions.clear = function()
				self.session:deselect()
				self.picked = self.session.picked
				self:reload()
			end
		elseif #self.groups > 0 then
			items[1] = {id = "search", label = t("Check Again"), icon = "arrow.clockwise"}
			actions.search = function() self:search() end
		end
	end
	if self.selecting or self.review or (self.similar and #self.groups > 0) then
		local onlyLive, known, bytes = Details.selection(files)
		if self.selecting then
			items[#items + 1] = {id = "copies", bottom = true, label = t((self.rule.id == "live" or onlyLive) and "Convert" or "Compress"), disabled = count == 0}
			actions.copies = function() Compression.batch(app, files) end
		end
		items[#items + 1] = {space = true}
		local remove = count == 0 and t("Select Files") or t(self.review and "Delete" or "To Delete") .. " (" .. count .. ")"
		if (self.review or self.similar) and count > 0 and known == count then
			remove = remove .. " · " .. (self.rule.id == "similar" and bytes < 100000000 and app.compareSize(bytes) or app.size(bytes))
		end
		items[#items + 1] = {id = "remove", identifier = self.similar and "similar.review", bottom = true, label = remove, destructive = true, disabled = count == 0}
		if not self.selecting then items[#items + 1] = {space = true} end
		actions.remove = function() self:proceed() end
	end
	local heading = (self.review or self.selecting) and title or self.title
	self.screen:bar(self.similar and #self.groups == 0 and "" or heading, items, actions)
	local grid = self.screen.refs and self.screen.refs.grid
	if not self.review and grid and #self.groups > 0 then app.ns.setGridTitle(grid, self.screen.page, title, 28, self.selecting and 0 or 22) end
end

function Grid:reload(anchor)
	if self.closed then return end
	self:collect()
	if self.picking and self.pending and #self.selected == 0 then return self:refresh() end
	self:bar()
	local counts = {}
	for i, group in ipairs(self.groups) do counts[i] = #group end
	local grid = self.screen.refs and self.screen.refs.grid
	if grid then
		if anchor then self.app.ns.reloadGrid(grid, counts, table.unpack(anchor))
		else self.app.ns.reloadGrid(grid, counts) end
	end
end

function Grid:compare(section, initial)
	local app, group = self.app, self.groups[section]
	local t, index = app.t, initial
	local page = app:push("", "Pager")
	local function bar()
		local selected = self.picked[group[index].id]
		local label = t("To Delete") .. " (" .. #self.selected .. ")"
		page:bar(t("Frame %1$@ of %2$@", index, #group), {
			{id = "review", icon = "trash", label = label, destructive = true, disabled = #self.selected == 0},
			{space = true}, {id = "toggle", identifier = "similar.toggle", bottom = true, label = t(selected and "Deselect" or "Select for Deletion")}, {space = true},
		}, {toggle = function() self:toggle(group[index]); bar() end, review = function() self:proceed() end})
	end
	local function frame(_, i)
		local m = group[i]
		local image
		local view, refs = xml.renderFile(views .. "Detail.etlua", {item = m, t = t, previewOnly = true,
			height = page:previewHeight(0.75), size = app.exactSize(m.bytes), attributes = Details.details(app, m),
			actions = {preview = function() app.ns.zoomImage(image, 5) end}}, app.ns)
		image = refs.originalPhoto
		return view
	end
	local refs = page:update({page = index, actions = {frame = frame, change = function(_, i) index = i; bar() end}})
	app.ns.reloadGrid(refs.pager, {#group})
	bar()
end

function Grid:proceed()
	if #self.selected == 0 then return end
	if not self.review then return Grid.open(self.app, self.rule, self.selected) end
	delete(self.app, self.screen, self, self.selected, nil, function()
		self.app:popTo(self.app.grid.screen)
	end)
end

function Grid:toggle(m)
	if self.session then self.session:toggle(m)
	else self.picked[m.id] = not self.picked[m.id] or nil end
	self:reload()
end

function Grid:remember()
	local grid = self.screen.refs and self.screen.refs.grid
	if self.session and grid then self.session:scroll(self.app.ns.gridPosition(grid)) end
end

function Grid:show()
	local function activate(section, index, hold)
		local m = self.groups[section][index]
		if hold and self.similar then return self:compare(section, index) end
		if hold and not self.review then self.selecting = true end
		if self.selecting or self.similar then self:toggle(m) else Compression.detail(self.app, m, self.review) end
	end
	local actions = {
		cell = function(...) return self:cell(...) end,
		header = function(...) return self:header(...) end,
		open = function(s,i) activate(s,i,false) end, hold = function(s,i) activate(s,i,true) end,
		settled = function()
			self:remember()
			if self.pending then self:refresh() end
		end,
	}
	self.screen:update({similar = self.similar, review = self.review, actions = actions})
	self:reload(self.session and self.session.anchor)
end

function Grid:refresh()
	if self.closed or self.review or (self.selecting and not self.picking) then return end
	if self.picking and #self.selected > 0 then self.pending = true; return end
	local grid = self.screen.refs and self.screen.refs.grid
	if self.app.stack[#self.app.stack] ~= self.screen or (grid and (grid.dragging or grid.decelerating)) then
		self.pending = true
		return
	end
	self.pending = false
	if self.similar then
		if not self.session then return end
		if self.inventory ~= self.app.library then
			self.session:reconcile(self.app.library)
			return self:displayResult(0)
		end
		if not self.session:measure(self.app.library) then return end
		self.app.results = self.session:summary()
	else
		self:loadGroup()
	end
	if grid then self:reload() end
end

function Grid:remove(items)
	local removed = {}
	for _, m in ipairs(items) do removed[m.id] = true end
	if self.similar then
		if self.session then
			self.session:reconcile(self.app.library, removed)
			self:displayResult(0)
		end
		return
	end
	self.selecting, self.picked = self.picking, {}
	if self.picking then
		local source = {}
		for _, m in ipairs(self.source) do if not removed[m.id] then source[#source + 1] = m end end
		self:setSource(source)
		self:reload()
		return
	end
	local keep = {}
	for _, group in ipairs(self.groups) do
		local row = {}
		for _, m in ipairs(group) do if not removed[m.id] then row[#row + 1] = m end end
		table.insert(keep, row)
	end
	self.groups = keep
	self:reload()
end

function Grid:displayResult(examined)
	local app, t = self.app, self.app.t
	self.session, self.inventory = app.similar, app.library
	self.groups, self.picked = self.session.groups, self.session.picked
	local skipped = self.session.skipped
	app.results = self.session:summary()
	Dashboard.draw(app)
	if #self.groups > 0 then
		if self.screen.refs and self.screen.refs.grid then return self:reload(self.session.anchor) end
		return self:show()
	end
	self:reload()
	self.screen:update({message = t(examined > 0 and skipped == examined and "Couldn’t compare shots" or "No similar shots found"),
		description = skipped == 0 and t("Comparing photos taken within 15 seconds. Videos and screenshots are skipped.")
			or t("Photos skipped — %1$@. Originals are not downloaded from iCloud.", skipped), actions = {}})
end

function Grid:search()
	local app, t = self.app, self.app.t
	if self.session then
		self:remember()
		self.session, self.inventory = nil, nil
		self.groups, self.picked = {}, {}
		self.screen:bar("", {}, {})
	end
	local inventory = app.library
	local ids = {}
	for _, m in ipairs(inventory:group("similar")) do table.insert(ids, m.id) end
	local function progress(e)
		if self.closed then return end
		if not e.groups then
			local counter = e.total > 0 and t("%1$@ of %2$@", e.checked, e.total) .. "\n" or ""
			self.screen:update({searching = true, message = t("Finding similar shots"),
				description = counter .. t("Comparing shots taken within 15 seconds on your iPhone. Nothing is downloaded from iCloud."), actions = {}})
			return
		end
		for _, group in ipairs(e.groups) do
			local matches = {}
			for _, id in ipairs(group) do
				local original = inventory:get(id)
				local item = original and app.library:similarShot(original)
				if item then table.insert(matches, item) end
			end
			if #matches >= 2 then table.insert(self.groups, matches) end
		end
		app.similar:replace(self.groups, e.skipped)
		self:displayResult(e.checked)
	end
	progress({total = 0})
	self.cancel = app.photos.similar(ids, progress)
end

function Grid:setSource(files)
	self.source = files
	local video, photo = false, false
	for _, m in ipairs(files) do
		if m.video then video = true else photo = true end
		if video and photo then break end
	end
	self.mixed = video and photo
	self:filter(self.mixed and self.filterIndex or 0)
end

function Grid:loadGroup()
	local files = self.app.library:group(self.rule.id, self.order)
	if self.picking then self:setSource(files) else self.groups = {files} end
end

local function open(app, rule, selection, picking)
	local t = app.t
	local self = setmetatable({app = app, rule = rule, review = selection ~= nil, similar = rule.id == "similar" and not selection,
		picking = picking, selecting = picking, order = "size", picked = {}, selected = {}, groups = {}}, Grid)
	self.title = picking and t("Choose Files") or rule.gb and t(rule.title, rule.gb) or t(rule.title)
	self.short = (picking or rule.gb) and self.title or t(rule.short)
	self.screen = app:push(self.review and t("To Delete") or self.similar and "" or self.short, "Grid", function()
		self:remember()
		self.closed = true
		if self.cancel then self.cancel() end
		if app.grid == self then app.grid = nil end
	end)
	if not selection then app.grid = self end
	self.screen.resume = function() if self.pending then self:refresh() end end
	if self.similar then
		if #app.similar.groups > 0 then
			app.similar:measure(app.library)
			self:displayResult(0)
		else self:search() end
	else
		if selection then self.groups = {selection} else self:loadGroup() end
		self:show()
	end
	return self
end
function Grid.open(app, rule, selection)
	return open(app, rule, selection, false)
end

function Grid.choose(app)
	return open(app, Library.byID.all, nil, true)
end

return Grid
