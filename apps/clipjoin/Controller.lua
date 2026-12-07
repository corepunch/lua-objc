local Model = require("data.model")
local Clips = require("apps.clipjoin.Model")
local Store = require("apps.clipjoin.Store")
local Localization = require("apps.clipjoin.helpers.Localization")
local Time = require("apps.clipjoin.helpers.Time")
local Overlays = require("apps.clipjoin.helpers.Overlays")
local Video = require("apps.clipjoin.services.Video")
local Template = require("ui.template")
local xml = require("ui.xml")

local Difference = require("ui.reorder").Difference
local APP = "apps/clipjoin/"
local formats = {
	{name = "portrait", label = "9:16", ratio = 9 / 16},
	{name = "square", label = "1:1", ratio = 1},
	{name = "landscape", label = "16:9", ratio = 16 / 9},
}
local Controller = {}
Controller.__index = Controller

function Controller.new(video, languages)
	return setmetatable({
		store = Store(), video = video, look = "original", muted = false,
		overlayBook = Overlays.new(), t = Localization.new(languages),
		resources = xml.loadResources(APP .. "resources.xml"),
	}, Controller)
end

function Controller:draw()
	local t = self.t
	local ordered, rows, actions = Clips:ordered(), {}, {}
	local total = 0
	local function bind(action)
		return Model.bound(self.store, function(...)
			if self.busy then return end
			action(...)
			self:draw()
		end)
	end
	local function edit(action)
		return bind(function(...)
			action(...)
			self.output = nil
		end)
	end

	actions.photos = bind(function() self:import() end)
	actions.formats = bind(function()
		self.overlayMode = nil
		self.pendingRatio = self.ratio
	end)
	for _, choice in ipairs(formats) do
		actions[choice.name] = bind(function()
			if self.pendingRatio == choice.ratio then return end
			self.pendingRatio = choice.ratio
			self:refreshPreview()
		end)
	end
	actions.applyFormat = bind(function()
		if self.ratio ~= self.pendingRatio then self.output = nil end
		self.ratio, self.pendingRatio = self.pendingRatio, nil
	end)
	actions.resume = bind(function()
		local changed = self.pendingRatio ~= self.ratio
		self.pendingRatio = nil
		if changed then self:refreshPreview() end
	end)
	actions.export = bind(function() self:export() end)
	actions.closeProject = bind(function()
		self.confirm({
			title = t("closeQuestion"),
			message = t("closeDetail"),
			destructive = t("discard"), cancel = t("cancel"),
			action = Model.bound(self.store, function()
				Clips:clear()
				self.output, self.message, self.seekRequest = nil, nil, nil
				self.selected, self.ratio, self.pendingRatio = nil, nil, nil
				self.look, self.muted = "original", false
				self:resetOverlays()
				self:refreshPreview()
				self:draw()
			end),
		})
	end)
	actions.toggleFilters = bind(function()
		self.overlayMode = nil
		self.showsFilters = not self.showsFilters
	end)
	actions.doneFilters = bind(function() self.showsFilters = false end)
	actions.timeline = bind(function(index, destination)
		local clip = ordered[index]
		if not clip then return end
		self.selected = clip.id
		if destination then
			Clips:reorder(Difference.new():move(index, destination))
			self.output = nil
			self:refreshPreview()
		end
		self.seekRequest = Clips:positionOf(clip.id)
	end)
	actions.toggleAudio = edit(function()
		self.muted = not self.muted
		self:refreshPreview()
	end)

	for index, clip in ipairs(ordered) do
		local duration = clip.finish - clip.start
		local position = total
		if self.selected == clip.id then
			actions.editClip = bind(function() self:beginTrim(clip, position) end)
		end
		total = total + duration
		table.insert(rows, {
			id = clip.id, selected = self.selected == clip.id, thumbnail = clip.thumbnail,
			accessibilityLabel = t("clipPosition", index, Time.short(duration)),
			duration = duration,
			width = math.floor(math.max(tonumber(self.resources.timelineMinWidth),
				math.min(tonumber(self.resources.timelineMaxWidth), duration * tonumber(self.resources.timelinePointsPerSecond)))),
		})
	end

	local overlay = self:overlayBindings(actions, bind)

	local filters, selectedFilter = {}, nil
	local thumbnails = self.filterThumbnails or {}
	for _, look in ipairs(self.video and self.video.filters or {}) do
		actions[look.id] = bind(function()
			if self.look == look.id then return end
			self.look, self.output = look.id, nil
			self:refreshPreview()
		end)
		local title = look.id == "original" and t("original") or look.title
		if self.look == look.id then selectedFilter = title end
		table.insert(filters, {
			id = look.id, title = title, selected = self.look == look.id,
			thumbnail = thumbnails[look.id] or (look.id == "original" and ordered[1] and ordered[1].thumbnail),
		})
	end

	local trim
	if self.trimming then
		local clip = self.trimming
		trim = {start = clip.start, finish = clip.finish, length = Time.short(clip.finish - clip.start)}
		actions.setTrimRange = edit(function(start, finish)
			clip:trim(start, finish)
			self.trimChanged = true
		end)
		actions.resetTrim = edit(function()
			clip:resetTrim()
			self.trimChanged = true
			self.seekRequest = 0
		end)
		actions.doneTrim = bind(function()
			self.trimming, self.trimPreview = nil, nil
			self.seekRequest = self.trimMoviePosition
			if self.trimChanged then self:refreshPreview() end
			self.trimChanged = nil
		end)
		actions.deleteTrimmedClip = edit(function()
			clip:delete()
			self.selected = nil
			self.trimming, self.trimPreview, self.trimChanged, self.seekRequest = nil, nil, nil, nil
			self:refreshPreview()
		end)
	end

	local formatLabel, localizedFormats = nil, {}
	for _, choice in ipairs(formats) do
		if choice.ratio == self.ratio then formatLabel = choice.label end
		localizedFormats[#localizedFormats + 1] = {
			name = choice.name, title = t(choice.name), label = choice.label, ratio = choice.ratio,
		}
	end
	local view, refs = self.template:update({
		t = t, formats = localizedFormats, pendingRatio = self.pendingRatio, formatLabel = formatLabel, ratio = self.ratio, selected = self.selected,
		rows = rows, actions = actions, length = Time.short(total),
		exporting = self.busy == "export", message = self.message or false,
		filters = filters, selectedFilter = selectedFilter, showsFilters = self.showsFilters == true,
		trim = trim, muted = self.muted, exported = self.output ~= nil,
		overlayItems = overlay.items, overlayMode = self.overlayMode, overlaySelected = overlay.selected,
		overlayDraft = self.overlayDraft or "", overlayEditing = self.overlayEditing ~= nil,
		overlayFull = overlay.full, stickers = Overlays.stickers,
		canSaveOverlayText = overlay.canSaveText,
		available = self.video ~= nil,
	})
	if refs and refs.overlayTextField and self.focusOverlayText then
		self.focusOverlayText = nil
		local ok, native = pcall(require, "UIKitNative")
		if ok then native._focus(refs.overlayTextField) end
	end
	if refs and refs.preview then
		local item = self.preview
		if self.trimming then item = self.trimPreview end
		refs.preview.playerItem = item
		local player = refs.preview.playbackPlayer
		if refs.timeline then
			refs.timeline.segments = rows
			refs.timeline.player = player
		end
		if refs.trimTimeline and self.trimming then
			refs.trimTimeline.file = self.trimming.file
			refs.trimTimeline.trimStart = self.trimming.start
			refs.trimTimeline.trimEnd = self.trimming.finish
			refs.trimTimeline.player = player
		end
		if item and self.seekRequest then
			refs.preview.position = self.seekRequest
			self.seekRequest = nil
		end
	end
	return view, refs
end

function Controller:resetOverlays()
	self.overlayBook = Overlays.new()
	self.overlayMode, self.overlayID, self.overlayEditing, self.overlayDraft = nil, nil, nil, nil
	self.focusOverlayText = nil
end

function Controller:overlayBindings(actions, bind)
	local book = self.overlayBook
	local selected = book:get(self.overlayID)
	local full = #book.items >= Overlays.limit
	local items = {}
	local function close(to)
		self.overlayMode, self.overlayEditing, self.overlayDraft = to, nil, nil
		self.focusOverlayText = nil
	end
	local function begin(kind, existing)
		if full and not existing then return end
		self.overlayEditing = existing and existing.id
		self.overlayMode = kind == "text" and "text" or "stickers"
		if kind == "text" then
			self.overlayDraft = existing and existing.text or ""
			self.focusOverlayText = true
		end
	end
	local function update(kind, text)
		local item = book:get(self.overlayEditing)
		if item then
			item.text = text
		else
			item = book:add(kind, text)
		end
		if not item then return end
		self.overlayID = item.id
		close("place")
		self:overlaysChanged()
	end
	local function saveText()
		if self.overlayMode ~= "text" then return end
		local text = Overlays.cleanText(self.overlayDraft)
		if text ~= "" then update("text", text) end
	end
	actions.overlays = bind(function()
		self.showsFilters = false
		close("layers")
	end)
	actions.newOverlayText = bind(function() begin("text") end)
	actions.newOverlaySticker = bind(function() begin("sticker") end)
	actions.overlayTextChanged = bind(function(value)
		self.overlayDraft = value
	end)
	actions.saveOverlayText = bind(saveText)
	actions.overlayTextCommand = function(command)
		if command ~= "submit" then return false end
		actions.saveOverlayText()
		return true
	end
	actions.cancelOverlayEdit = bind(function()
		close(self.overlayEditing and "place" or "layers")
	end)
	actions.backToOverlays = bind(function() close("layers") end)
	actions.doneOverlays = bind(function() close(nil) end)
	for _, sticker in ipairs(Overlays.stickers) do
		actions["sticker_" .. sticker.id] = bind(function()
			if self.overlayMode == "stickers" then update("sticker", sticker.text) end
		end)
	end
	for _, item in ipairs(book.items) do
		local label = self.t(item.kind == "text" and "editTextNamed" or "editStickerNamed", item.text)
		local cut = utf8.offset(item.text, 17)
		items[#items + 1] = {
			id = item.id, short = cut and item.text:sub(1, cut - 1) .. "…" or item.text, label = label,
		}
		actions["chooseOverlay_" .. item.id] = bind(function()
			self.overlayID = item.id
			close("place")
		end)
	end
	if selected then
		actions.editOverlay = bind(function() begin(selected.kind, selected) end)
		actions.deleteOverlay = bind(function()
			book:remove(selected.id)
			self.overlayID = nil
			close("layers")
			self:overlaysChanged()
		end)
		local function move(dx, dy)
			return bind(function()
				if Overlays.move(selected, dx, dy) then self:overlaysChanged() end
			end)
		end
		local finishDrag = bind(function(event)
			local refs = self.template.refs
			local preview = refs and refs.preview
			if not preview or not self.ratio then return end
			local viewport = preview.frame.size
			local width, height = Overlays.displaySize(viewport.width, viewport.height, self.ratio,
				tonumber(self.resources.maximumPreviewCrop))
			if width <= 0 or height <= 0 then return end
			if Overlays.move(selected, event.translation.x / width, event.translation.y / height) then self:overlaysChanged() end
		end)
		actions.dragOverlay = function(event)
			if event.state == "ended" and event.translation then finishDrag(event) end
		end
		local step = Overlays.moveStep
		actions.moveOverlayLeft, actions.moveOverlayRight = move(-step, 0), move(step, 0)
		actions.moveOverlayUp, actions.moveOverlayDown = move(0, -step), move(0, step)
		local function resize(delta)
			return bind(function()
				if Overlays.resize(selected, delta) then self:overlaysChanged() end
			end)
		end
		actions.shrinkOverlay, actions.growOverlay = resize(-Overlays.sizeStep), resize(Overlays.sizeStep)
	end
	return {
		items = items, selected = selected, full = full,
		canSaveText = Overlays.cleanText(self.overlayDraft) ~= "" and (not full or self.overlayEditing ~= nil),
	}
end

function Controller:overlaysChanged()
	self.output = nil
	-- Preserve the visible paused frame while a fresh composition is made.
	local refs = self.template.refs
	local player = refs and refs.preview
	if player and player.playerItem then
		local currentTime = player.position
		if type(currentTime) == "number" and currentTime >= 0 then self.overlaySeek = currentTime end
	end
	self:refreshPreview(true)
end

function Controller:beginTrim(clip, moviePosition)
	local request = {}
	self.trimming, self.trimPreview, self.trimRequest = clip, nil, request
	self.trimMoviePosition, self.seekRequest = moviePosition, clip.start
	self.showsFilters, self.overlayMode = false, nil
	-- Edit against the complete source clip so both handles can extend the range.
	local source = {{file = clip.file, start = 0, finish = clip.duration}}
	self.video.prepare(source, self.look, self.muted, false, Model.bound(self.store, function(result, message)
		if self.trimRequest ~= request or self.trimming ~= clip then return end
		self.trimPreview = result
		if message then self.message = message end
		self:draw()
	end), self.ratio, self.overlayBook:snapshot())
end

function Controller:refreshPreview(keepFrame)
	if not keepFrame then
		self.overlaySeek = nil
		if self.selected then self.seekRequest = Clips:positionOf(self.selected) end
		self.preview = nil
	end
	self.previewRequest = {}
	local rows, request = Clips:ordered(), self.previewRequest
	local source = rows[1] and rows[1].file
	if source ~= self.filterSource then
		self.filterSource, self.filterThumbnails = source, nil
		if source then
			self.video.filterThumbnails(source, Model.bound(self.store, function(thumbnails)
				if self.filterSource ~= source then return end
				self.filterThumbnails = thumbnails
				self:draw()
			end))
		end
	end
	if #rows == 0 then
		self.ratio, self.selected, self.pendingRatio = nil, nil, nil
		self.look, self.muted = "original", false
		self.showsFilters, self.seekRequest = false, nil
		self:resetOverlays()
		return
	end
	self.video.prepare(rows, self.look, self.muted, false, Model.bound(self.store, function(result, message)
		if self.previewRequest ~= request then return end
		if result or not keepFrame then self.preview = result end
		if keepFrame then self.seekRequest, self.overlaySeek = self.overlaySeek, nil end
		if message then self.message = message end
		self:draw()
	end), self.pendingRatio or self.ratio, self.overlayBook:snapshot())
end

function Controller:import()
	self.busy, self.message = "import", nil
	self.video.pick(Model.bound(self.store, function(files, message)
		self.busy, self.message = nil, message
		if files and #files > 0 then
			Clips:append(files)
			self.output = nil
			self.ratio = self.ratio or formats[1].ratio
			self:refreshPreview()
		end
		self:draw()
	end))
end

function Controller:export()
	if self.output then
		self.video.present(self.output)
		return
	end
	self.busy, self.message = "export", nil
	self.video.prepare(Clips:ordered(), self.look, self.muted, true,
		Model.bound(self.store, function(result, message)
			self.busy, self.message = nil, message
			self.output = result
			self:draw()
			if result then self.video.present(result) end
		end), self.ratio, self.overlayBook:snapshot())
end

function Controller:createWindow()
	local ns = require("ns")
	self.confirm = ns.confirm
	local isUIKit, native = pcall(require, "UIKitNative")
	if isUIKit and native._pickVideos and not self.video then self.video = Video.new(native) end
	local config, refs = xml.renderFile(APP .. "views/layouts/Window.etlua", {}, ns)
	local window = ns.Window(config)
	self.template = Template.new(refs.editor, APP .. "views/pages/Editor.etlua", ns, function() return self.resources end)
	Model.bound(self.store, function() self:draw() end)()
	if self.video then self.template.actions.photos() end
	return window
end

return Controller
