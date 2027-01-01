local Routes = require("data.routes")
local Grid = require("apps.photos.pages.Grid")
local Sessions = require("apps.photos.models.Session")
local Compression = require("apps.photos.helpers.Compression")

-- Series of similar shots. The groups, the picks and the place in the list
-- are the saved review's (models/SimilarReview.lua). `progress` is set while
-- shots are being compared. Series show up at the bottom as they are found,
-- and leaving keeps them: the next visit compares the rest.
local Similar = Routes.extend(Grid, {similar = true})

function Similar:init()
	Grid.init(self)
	local review = self.session.review
	if #review.groups == 0 then review:start() end
	if review.before then self.progress = {checked = 0, total = 0} end
end

function Similar:activate()
	self.visit = {}
	self.session.reviewing = self.visit
	if self.progress then self:ask() end
end

function Similar:deactivate()
	Grid.deactivate(self)
	self:remember()
	if self.cancel then self.cancel() end
	-- The page may already be open again: that visit keeps the review.
	if self.session.reviewing == self.visit then self.session.reviewing = nil end
end

function Similar:remember()
	if self.grid then self.session.review:scroll(self.app.grid:position(self.grid)) end
end

function Similar:anchor() return self.session.review.anchor end
function Similar:frozen() return self.progress ~= nil and #self.session.review.groups == 0 end

function Similar:show(change)
	local review = self.session.review
	self.groups, self.picked, self.changes, self.batches = review.groups, review.picked, review.changes, review.batches
	self.session:reviewed()
	self:changed(change)
end

-- Takes over what changed in the review since the last draw. A removal on
-- screen is finished first: the grid can only show one change at a time.
function Similar:catchUp()
	local review = self.session.review
	if self.removing then return end
	if self.changes ~= review.changes then return self:show() end
	if self.batches == review.batches then return end
	self.groups, self.batches = review.groups, review.batches
	self.session:reviewed()
	self.change = self.change or {append = true}
end

function Similar:load()
	local review, library = self.session.review, self.session.library
	if self.library ~= library then
		self.library = library
		review:reconcile(library)
		self:show({anchor = review.anchor})
	elseif review:measure(library) then self:show() end
end

function Similar:drop(gone)
	local review, previous = self.session.review, self.groups
	review:reconcile(self.session.library, gone)
	self.removed = true
	-- Series the grid has not shown yet can't be part of an animated removal.
	self:show(self.batches == review.batches and {previous = previous} or {anchor = review.anchor})
end

function Similar:data()
	self:sync()
	local review, t = self.session.review, self.app.text.t
	local progress = self.progress
	if progress and #review.groups == 0 then
		local counter = progress.total > 0 and t("%1$@ of %2$@", progress.checked, progress.total) .. "\n" or ""
		return {navigationTitle = "", items = {}, searching = true, message = t("Finding similar shots"),
			description = counter .. t("Comparing shots taken within 15 seconds on your iPhone. Nothing is downloaded from iCloud.")}
	end
	self:catchUp()
	if #self.groups == 0 then
		local skipped = review.skipped
		return {navigationTitle = "", items = {},
			message = t(self.examined and skipped == self.examined and "Couldn’t compare shots" or "No similar shots found"),
			description = skipped == 0 and t("Comparing photos taken within 15 seconds. Videos and screenshots are skipped.")
				or t("Photos skipped — %1$@. Originals are not downloaded from iCloud.", skipped)}
	end
	local picking = #self.selected > 0
	local items = {{space = true}, picking and self:removeItem()
		or {id = "extras", bottom = true, label = t("Keep One of Each")}, {space = true}}
	if picking then table.insert(items, 1, {id = "clear", label = t("Deselect All")})
	elseif not progress then table.insert(items, 1, {id = "search", label = t("Check Again"), icon = "arrow.clockwise"}) end
	local comparing = progress and progress.total > 0
		and t("Finding similar shots") .. " · " .. t("%1$@ of %2$@", progress.checked, progress.total) or nil
	return {navigationTitle = t("Similar Shots"), similar = true, note = self:note() or comparing, items = items,
		gridTitle = {grid = "grid", text = t("Similar Shots"), start = 28, distance = 22}}
end

function Similar:header(section)
	local text = self.app.text
	local t = text.t
	return self:heading(section, {heading = section == 1 and t("Similar Shots"), name = text.date(self.groups[section][1].date),
		button = t("Compare"), hint = section == 1 and t("Tap photos to select them for deletion.")},
		function() self:hold(section, 1) end)
end

function Similar:open(section, index)
	if self.deleting then return end
	self.session.review:toggle(self.groups[section][index])
end

function Similar:hold(section, index)
	if not self.deleting then self.app.push("compare", {section = section, index = index}) end
end

-- Only picks: the person looks through them and deletes, or taps to keep more.
function Similar:extras() self.session.review:pickExtras() end
function Similar:clear() self.session.review:deselect() end

function Similar:settled()
	self:remember()
	Grid.settled(self)
end

function Similar:search()
	self.session.review:start()
	self.progress, self.removed = {checked = 0, total = 0}, nil
	self:show()
	self:ask()
end

function Similar:ask()
	local session, review, ids = self.session, self.session.review, {}
	for _, m in ipairs(session.library:group("similar")) do
		if m.date < review.before then ids[#ids + 1] = m.id end
	end
	self.cancel = self.app.compareShots(ids, function(event)
		if self.closed then return end
		local found, library = {}, session.library
		for _, group in ipairs(event.groups) do
			local matches = {}
			for _, id in ipairs(group) do
				local original = not session.gone[id] and library:get(id)
				matches[#matches + 1] = original and library:similarShot(original) or nil
			end
			if #matches >= 2 then found[#found + 1] = matches end
		end
		self.progress = not event.done and event or nil
		self.examined = event.checked > 0 and event.checked or nil
		if event.done or event.before then
			review:found(found, event.skipped, not event.done and event.before or nil)
		end
		if event.done then session:reviewed() end
		self.app.refresh()
	end)
end

-- One series, a frame at a time. `section` and `index` say where to start.
local Compare = {view = "pages/Pager", toolbar = "layouts/Toolbar", content = {frame = true}}

function Compare:init()
	self.session = Sessions:current()
	self.group, self.index = self.session.review.groups[self.params.section], self.params.index
	self.start, self.change = self.index, true
end

function Compare:deactivate() self.closed = true end

function Compare:data()
	local t, picked = self.app.text.t, self.session.review.picked[self.group[self.index].id]
	return {navigationTitle = t("Frame %1$@ of %2$@", self.index, #self.group), start = self.start, items = {
		{id = "remove", icon = "trash", label = t("Delete"), destructive = true}, {space = true},
		{id = "toggle", identifier = "similar.toggle", bottom = true, label = t(picked and "Deselect" or "Select for Deletion")}, {space = true}}}
end

function Compare:rendered(refs)
	if self.change then self.app.grid:reload(refs.pager, {self.group}) end
	self.change = nil
end

function Compare:frame(_, index)
	local app, m, image = self.app, self.group[index]
	local view, refs = app.grid:render("pages/Detail", {item = m, t = app.text.t, previewOnly = true,
		height = app.previewHeight(0.75), size = app.text.exactSize(m.bytes), attributes = Compression.details(app.text, m),
		actions = {preview = function() app.grid:zoom(image) end}})
	image = refs.originalPhoto
	return view
end

function Compare:turned(_, index) self.index = index end
function Compare:toggle() self.session.review:toggle(self.group[self.index]) end

-- Only the frame on screen. Picks elsewhere in the list are not visible here.
function Compare:remove()
	local m = self.group[self.index]
	self.app.remove(self, {m}, function()
		local session, left = self.session, {}
		session.review:reconcile(session.library, {[m.id] = true})
		for _, other in ipairs(self.group) do left[other.id] = true end
		-- Show the next frame, or go back once nothing is left to compare.
		for _, group in ipairs(session.review.groups) do
			if left[group[1].id] then
				self.group, self.index, self.change = group, math.min(self.index, #group), true
				return
			end
		end
		self.app.pop()
	end)
end

return {similar = Similar, compare = Compare}
