local Model = require("data.model")
local Clips = require("apps.clipjoin.Model")
local Store = require("apps.clipjoin.Store")
local Time = require("apps.clipjoin.helpers.Time")
local Video = require("apps.clipjoin.services.Video")
local Template = require("ui.template")
local xml = require("ui.xml")

local Difference = require("ui.reorder").Difference
local APP = "apps/clipjoin/"
local formats = {
	{name = "portrait", title = "Portrait", label = "9:16", ratio = 9 / 16},
	{name = "square", title = "Square", label = "1:1", ratio = 1},
	{name = "landscape", title = "Landscape", label = "16:9", ratio = 16 / 9},
}
local Controller = {}
Controller.__index = Controller

function Controller.new(video)
	return setmetatable({
		store = Store(), video = video, look = "original", muted = false,
		resources = xml.loadResources(APP .. "resources.xml"),
	}, Controller)
end

function Controller:draw()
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
			title = "Close project?",
			message = "The current edit will be discarded. Your original videos stay in your library.",
			destructive = "Discard Edit",
			action = Model.bound(self.store, function()
				Clips:clear()
				self.output, self.message, self.seekRequest = nil, nil, nil
				self.selected, self.ratio, self.pendingRatio = nil, nil, nil
				self.look, self.muted = "original", false
				self:refreshPreview()
				self:draw()
			end),
		})
	end)
	actions.toggleFilters = bind(function() self.showsFilters = not self.showsFilters end)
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
			accessibilityLabel = "Clip " .. index .. ", " .. Time.short(duration),
			duration = duration,
			width = math.floor(math.max(tonumber(self.resources.timelineMinWidth),
				math.min(tonumber(self.resources.timelineMaxWidth), duration * tonumber(self.resources.timelinePointsPerSecond)))),
		})
	end

	local filters, selectedFilter = {}, nil
	local thumbnails = self.filterThumbnails or {}
	for _, look in ipairs(self.video and self.video.filters or {}) do
		actions[look.id] = bind(function()
			if self.look == look.id then return end
			self.look, self.output = look.id, nil
			self:refreshPreview()
		end)
		if self.look == look.id then selectedFilter = look.title end
		table.insert(filters, {
			id = look.id, title = look.title, selected = self.look == look.id,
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

	local formatLabel
	for _, choice in ipairs(formats) do
		if choice.ratio == self.ratio then formatLabel = choice.label end
	end
	local view, refs = self.template:update({
		formats = formats, pendingRatio = self.pendingRatio, formatLabel = formatLabel, ratio = self.ratio, selected = self.selected,
		rows = rows, actions = actions, length = Time.short(total),
		busy = self.busy or false, message = self.message or false,
		filters = filters, selectedFilter = selectedFilter, showsFilters = self.showsFilters == true,
		trim = trim, muted = self.muted, exported = self.output ~= nil,
		available = self.video ~= nil,
	})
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

function Controller:beginTrim(clip, moviePosition)
	local request = {}
	self.trimming, self.trimPreview, self.trimRequest = clip, nil, request
	self.trimMoviePosition, self.seekRequest = moviePosition, clip.start
	self.showsFilters = false
	-- Edit against the complete source clip so both handles can extend the range.
	local source = {{file = clip.file, start = 0, finish = clip.duration}}
	self.video.prepare(source, self.look, self.muted, false, Model.bound(self.store, function(result, message)
		if self.trimRequest ~= request or self.trimming ~= clip then return end
		self.trimPreview = result
		if message then self.message = message end
		self:draw()
	end), 0)
end

function Controller:refreshPreview()
	if self.selected then self.seekRequest = Clips:positionOf(self.selected) end
	self.preview, self.previewRequest = nil, {}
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
		return
	end
	self.video.prepare(rows, self.look, self.muted, false, Model.bound(self.store, function(result, message)
		if self.previewRequest ~= request then return end
		self.preview = result
		if message then self.message = message end
		self:draw()
	end), self.pendingRatio or self.ratio)
end

function Controller:import()
	self.busy, self.message = "Importing videos…", nil
	self.video.pick(Model.bound(self.store, function(files, message)
		self.busy, self.message = nil, message
		if files and #files > 0 then
			if self.pendingRatio and not self.ratio then Clips:clear() end
			Clips:append(files)
			self.output = nil
			if not self.ratio then
				local source = files[1].aspectRatio or formats[1].ratio
				self.pendingRatio = formats[1].ratio
				for _, choice in ipairs(formats) do
					if math.abs(math.log(source / choice.ratio)) < math.abs(math.log(source / self.pendingRatio)) then
						self.pendingRatio = choice.ratio
					end
				end
			end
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
	self.busy, self.message = "Exporting video…", nil
	self.video.prepare(Clips:ordered(), self.look, self.muted, true,
		Model.bound(self.store, function(result, message)
			self.busy, self.message = nil, message
			self.output = result
			self:draw()
			if result then self.video.present(result) end
		end), self.ratio)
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
