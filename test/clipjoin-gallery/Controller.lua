-- Store screenshot fixture. It uses the real editor, native video pipeline,
-- and local sample clips; this entry is never included in the release build.
local Controller = require("apps.clipjoin.Controller")
local Gallery = {}

-- User-entered example text is distinct from the shipped app strings; show
-- what a user would actually type in their language in the marketing scene.
local exampleText = {
	["en-US"] = "Weekend by the sea",
	["de-DE"] = "Wochenende am Meer",
	["es-ES"] = "Un finde junto al mar",
	["fr-FR"] = "Week-end à la mer",
	it = "Weekend al mare",
	["pt-BR"] = "Fim de semana no mar",
	ru = "Выходные у моря",
	ja = "海辺の週末",
	ko = "바닷가의 주말",
	["zh-Hans"] = "海边的周末",
}

local scenes = {
	join = {"waterfall", "forest", "mountains"},
	text = {"coast", "waterfall", "forest"},
	stickers = {"mountains", "coast", "forest"},
	filters = {"forest", "waterfall", "coast"},
	trim = {"waterfall", "sunrise", "coast"},
	format = {"sample-b", "coast", "forest"},
}

function Gallery.new()
	local native = require("UIKitNative")
	local shot = os.getenv("CLIPJOIN_GALLERY_SHOT") or "join"
	local app = Controller.new({
		filters = native._videoFilters(),
		filterThumbnails = native._videoFilterThumbnails,
		pick = function(done)
			local paths = {}
			for _, name in ipairs(assert(scenes[shot], "Unknown Clip Join gallery shot")) do
				paths[#paths + 1] = assert(os.getenv("CLIPJOIN_GALLERY_MEDIA")) .. "/" .. name .. ".mp4"
			end
			native._loadVideoFiles(paths, done)
		end,
		prepare = native._prepareVideo,
		present = native._presentVideo,
	})
	local requested = os.getenv("CLIPJOIN_GALLERY_LOCALE")
	if requested then
		local expected = ({["en-US"] = "en", ["de-DE"] = "de",
			["es-ES"] = "es", ["fr-FR"] = "fr"})[requested] or requested
		assert(app.t and app.t.locale == expected, ("Expected locale %s, editor resolved %s")
			:format(expected, tostring(app.t and app.t.locale)))
	end
	return setmetatable({app = app, native = native, shot = shot}, {__index = Gallery})
end

function Gallery:createWindow()
	local app, native, shot = self.app, self.native, self.shot
	local window = app:createWindow()
	local function act(name, ...)
		assert(app.template.actions[name], "No action: " .. name)(...)
	end
	local function waitFor(ready, callback, attempt)
		if ready() then callback(); return end
		assert((attempt or 0) < 80, "Gallery timed out: " .. shot .. ": " .. tostring(app.message))
		native._timerAfter(.25, function() waitFor(ready, callback, (attempt or 0) + 1) end)
	end
	local function capture()
		require("ns")._captureInternal()
	end
	waitFor(function() return app.preview and app.template.refs.timeline and not app.busy end, function()
		if shot == "text" then
			act("overlays")
			act("newOverlayText")
			act("overlayTextChanged", exampleText[os.getenv("CLIPJOIN_GALLERY_LOCALE")] or exampleText["en-US"])
			act("saveOverlayText")
			act("moveOverlayDown")
			act("moveOverlayDown")
			waitFor(function() return app.preview ~= nil and app.template.refs.overlayPlacementStrip ~= nil end, capture)
		elseif shot == "stickers" then
			act("overlays")
			act("newOverlaySticker")
			act("sticker_sparkles")
			act("moveOverlayUp")
			act("moveOverlayRight")
			act("growOverlay")
			waitFor(function() return app.preview ~= nil and app.template.refs.overlayPlacementStrip ~= nil end, function()
				act("newOverlaySticker")
				capture()
			end)
		elseif shot == "filters" then
			act("toggleFilters")
			act("clarendon")
			waitFor(function() return app.preview and app.filterThumbnails end, capture)
		elseif shot == "trim" then
			act("timeline", 2)
			act("editClip")
			waitFor(function() return app.trimPreview end, function()
				act("setTrimRange", 0.3, app.trimming.duration - 0.3)
				capture()
			end)
		elseif shot == "format" then
			act("formats")
			act("square")
			waitFor(function() return app.preview and app.template.refs.formatStrip end, capture)
		else
			capture()
		end
	end)
	return window
end

return Gallery
