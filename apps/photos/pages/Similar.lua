local Routes = require("data.routes")
local Grid = require("apps.photos.pages.Grid")
local Sessions = require("apps.photos.models.Session")
local SimilarReview = require("apps.photos.models.SimilarReview")
local Compression = require("apps.photos.helpers.Compression")

-- Series of similar shots. The groups, the picks and the place in the list
-- are the saved review's (models/SimilarReview.lua). `progress` is set while
-- shots are being compared.
local Similar = Routes.extend(Grid, {similar = true})

function Similar:init()
	Grid.init(self)
	if #self.session.review.groups == 0 then self.progress = {checked = 0, total = 0} end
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
	if self.grid and not self.progress then self.session.review:scroll(self.app.grid:position(self.grid)) end
end

function Similar:anchor() return self.session.review.anchor end
function Similar:frozen() return self.progress ~= nil end

function Similar:show(change)
	local review = self.session.review
	self.groups, self.picked, self.changes = review.groups, review.picked, review.changes
	self.session:reviewed()
	self:changed(change)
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
	if self.progress then return end
	local previous = self.groups
	self.session.review:reconcile(self.session.library, gone)
	self.removed = true
	self:show({previous = previous})
end

function Similar:data()
	self:sync()
	local review, t = self.session.review, self.app.text.t
	local progress = self.progress
	if progress then
		local counter = progress.total > 0 and t("%1$@ of %2$@", progress.checked, progress.total) .. "\n" or ""
		return {navigationTitle = "", items = {}, searching = true, message = t("Finding similar shots"),
			description = counter .. t("Comparing shots taken within 15 seconds on your iPhone. Nothing is downloaded from iCloud.")}
	end
	-- Shots were picked in the comparison.
	if self.changes ~= review.changes then self:show() end
	if #self.groups == 0 then
		local skipped = review.skipped
		return {navigationTitle = "", items = {},
			message = t(self.examined and skipped == self.examined and "Couldn’t compare shots" or "No similar shots found"),
			description = skipped == 0 and t("Comparing photos taken within 15 seconds. Videos and screenshots are skipped.")
				or t("Photos skipped — %1$@. Originals are not downloaded from iCloud.", skipped)}
	end
	local first = #self.selected > 0 and {id = "clear", label = t("Deselect All")}
		or {id = "search", label = t("Check Again"), icon = "arrow.clockwise"}
	return {navigationTitle = t("Similar Shots"), similar = true, note = self:note(),
		items = {first, {space = true}, #self.selected > 0 and self:removeItem()
			or {id = "extras", bottom = true, label = t("Keep One of Each")}, {space = true}},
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
	self:remember()
	self.progress = {checked = 0, total = 0}
	self.groups, self.picked = {}, {}
	self:changed()
	self:ask()
end

function Similar:ask()
	local session, library, ids, found = self.session, self.session.library, {}, {}
	for _, m in ipairs(library:group("similar")) do table.insert(ids, m.id) end
	self.cancel = self.app.compareShots(ids, function(event)
		if self.closed then return end
		if not event.groups then
			self.progress = event
			return self.app.refresh()
		end
		for _, group in ipairs(event.groups) do
			local matches = {}
			for _, id in ipairs(group) do
				local original = library:get(id)
				local item = original and session.library:similarShot(original)
				if item then table.insert(matches, item) end
			end
			if #matches >= 2 then table.insert(found, matches) end
		end
		-- Start with the series that take up the most space.
		session.review:replace(SimilarReview.largestFirst(found), event.skipped)
		self.progress, self.examined = nil, event.checked > 0 and event.checked or nil
		self.library, self.revision = session.library, session.revision
		self:show()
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
