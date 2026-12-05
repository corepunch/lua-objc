local Model = require("data.model")
local Clips = require("apps.clipjoin.Model")
local Store = require("apps.clipjoin.Store")
local Time = require("apps.clipjoin.helpers.Time")
local Video = require("apps.clipjoin.services.Video")
local Template = require("ui.template")
local xml = require("ui.xml")

local APP = "apps/clipjoin/"
local Controller = {}
Controller.__index = Controller

function Controller.new(video)
	return setmetatable({store = Store(), video = video, look = "original", muted = false}, Controller)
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

	actions.photos = bind(function() self:import("photos") end)
	actions.files = bind(function() self:import("files") end)
	actions.export = bind(function() self:export() end)
	actions.reorder = edit(function(difference)
		Clips:reorder(difference)
		self:refreshPreview()
	end)
	actions.selectClip = bind(function(_, index)
		self.trimming = ordered[index]
	end)
	actions.removeClip = edit(function(index)
		local clip = ordered[index]
		if not clip then return end
		clip:delete()
		self:refreshPreview()
	end)
	actions.mute = edit(function(value)
		self.muted = value
		self:refreshPreview()
	end)

	for _, clip in ipairs(ordered) do
		local duration = clip.finish - clip.start
		total = total + duration
		table.insert(rows, {
			id = clip.id, name = clip.name, length = Time.short(duration),
			thumbnail = clip.thumbnail or "", symbol = "film",
		})
	end

	local filters = {}
	local thumbnails = self.filterThumbnails or {}
	for _, look in ipairs(self.video and self.video.filters or {}) do
		actions[look.id] = edit(function()
			self.look = look.id
			self:refreshPreview()
		end)
		table.insert(filters, {
			id = look.id, title = look.title, selected = self.look == look.id,
			thumbnail = thumbnails[look.id] or (look.id == "original" and ordered[1] and ordered[1].thumbnail),
		})
	end

	local trim
	if self.trimming then
		local clip = self.trimming
		trim = {
			name = clip.name, start = clip.start, finish = clip.finish, duration = clip.duration,
			startText = Time.short(clip.start), finishText = Time.short(clip.finish),
		}
		actions.startTrim = edit(function(value)
			clip:trim("start", value)
			self.trimChanged = true
		end)
		actions.endTrim = edit(function(value)
			clip:trim("finish", value)
			self.trimChanged = true
		end)
		actions.resetTrim = edit(function()
			clip:resetTrim()
			self.trimChanged = true
		end)
		actions.doneTrim = bind(function()
			self.trimming = nil
			if self.trimChanged then self:refreshPreview() end
			self.trimChanged = nil
		end)
		actions.deleteTrimmedClip = edit(function()
			clip:delete()
			self.trimming, self.trimChanged = nil, nil
			self:refreshPreview()
		end)
	end

	local view, refs = self.template:update({
		rows = rows, actions = actions, length = Time.short(total),
		busy = self.busy or false, message = self.message or false,
		filters = filters, trim = trim, muted = self.muted, exported = self.output ~= nil,
		available = self.video ~= nil,
	})
	if refs and refs.preview then refs.preview.playerItem = self.preview end
	return view, refs
end

function Controller:refreshPreview()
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
	if #rows == 0 then return end
	self.video.prepare(rows, self.look, self.muted, false, Model.bound(self.store, function(result, message)
		if self.previewRequest ~= request then return end
		self.preview = result
		if message then self.message = message end
		self:draw()
	end))
end

function Controller:import(source)
	self.busy, self.message = "Importing videos…", nil
	self.video.pick(source, Model.bound(self.store, function(files, message)
		self.busy, self.message = nil, message
		if files and #files > 0 then
			Clips:append(files)
			self.output = nil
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
		end))
end

function Controller:createWindow()
	local ns = require("ns")
	local isUIKit, native = pcall(require, "UIKitNative")
	if isUIKit and native._pickVideos and not self.video then self.video = Video.new(native) end
	local config, refs = xml.renderFile(APP .. "views/layouts/Window.etlua", {}, ns)
	local window = ns.Window(config)
	local resources = xml.loadResources(APP .. "resources.xml")
	self.template = Template.new(refs.editor, APP .. "views/pages/Editor.etlua", ns, function() return resources end)
	Model.bound(self.store, function() self:draw() end)()
	return window
end

return Controller
