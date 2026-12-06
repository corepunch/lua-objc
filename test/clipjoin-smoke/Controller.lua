-- Launch in the bundled UIKit runtime with two local fixture paths.
local Controller = require("apps.clipjoin.Controller")
local Smoke = {}

local function geometry(view)
	local frame = view.frame
	return ("%g,%g,%g,%g"):format(frame.origin.x, frame.origin.y, frame.size.width, frame.size.height)
end

local function report(result)
	local file = assert(io.open(assert(os.getenv("CLIPJOIN_REPORT_PATH")), "w"))
	file:write(result)
	file:close()
end

function Smoke.new()
	local native = require("UIKitNative")
	local app
	app = Controller.new({
		filters = native._videoFilters(),
		filterThumbnails = native._videoFilterThumbnails,
		pick = function(done)
			local paths = {assert(os.getenv("CLIPJOIN_FIRST")), assert(os.getenv("CLIPJOIN_SECOND"))}
			for _, name in ipairs({"CLIPJOIN_THIRD", "CLIPJOIN_FOURTH"}) do
				local path = os.getenv(name)
				if path then table.insert(paths, path) end
			end
			native._loadVideoFiles(paths, done)
		end,
		prepare = function(clips, look, muted, exporting, done, ratio)
			local started = exporting and native._uptime()
			native._prepareVideo(clips, look, muted, exporting, function(result, error)
				if error then report(error) end
				if result and started then print(("Export completed in %.3f s"):format(native._uptime() - started)) end
				done(result, error)
			end, ratio)
		end,
		present = function(result)

			local path = result.url.path
			pcall(function() result.url = nil end)
			assert(result.url.path == path, "Export ownership must be immutable")
			local movie = assert(io.open(path, "rb"))
			local payload = movie:read("*a")
			movie:close()
			assert(#payload > 1000 and payload:sub(5, 8) == "ftyp", "Expected a playable MP4 container")
			local copy = assert(io.open(assert(os.getenv("CLIPJOIN_MOVIE_PATH")), "wb"))
			copy:write(payload)
			copy:close()
			report("OK")
			if os.getenv("CLIPJOIN_SHOW_SHARE") then native._presentVideo(result) end
			require("ns")._captureInternal()
		end,
	})
	local spacing = tonumber(os.getenv("CLIPJOIN_TIMELINE_SPACING"))
	if spacing then app.resources.timelineSpacing = spacing end
	return setmetatable({app = app}, {__index = Smoke})
end

function Smoke:createWindow()
	local app = self.app
	local window = app:createWindow()
	local originalDraw = app.draw
	function app:draw()
		local view, refs = originalDraw(self)
		if self.message then
			report(self.message)
		end
		if os.getenv("CLIPJOIN_FORMAT_PANEL") and refs.formatStrip then
			if self.preview and not self.didPreview then
				self.didPreview = true
				assert(refs.preview.playerItem == self.preview, "The format panel keeps the inline preview")
				report("Format ready")
				require("ns")._captureInternal()
			end
		elseif os.getenv("CLIPJOIN_FORMAT_PANEL") and refs.timeline then
			self.template.actions.formats()
		elseif not self.busy and refs.timeline and not self.didTest and not os.getenv("CLIPJOIN_STRAIGHT_EXPORT") then
			self.didTest = true
			require("UIKitNative")._testMovieMove(refs.timeline, 2, 1)
			assert(self.template.bindings.rows[1].id == 2, "The first native move should lead with clip two")
			require("UIKitNative")._testMovieMove(self.template.refs.timeline, 1, 2)
			assert(self.template.bindings.rows[1].id == 1, "The retained timeline must handle another move")
			self.template.actions.timeline(2)
			self.template.actions.editClip()
			self.template.actions.setTrimRange(0.25, self.trimming.duration - 0.1)
			if not os.getenv("CLIPJOIN_TRIM_PANEL") then
				self.template.actions.doneTrim()
				self.template.actions[os.getenv("CLIPJOIN_FILTER") or "moon"]()
				if os.getenv("CLIPJOIN_FILTER_PANEL") then self.template.actions.toggleFilters() end
			end
		elseif self.trimPreview and os.getenv("CLIPJOIN_TRIM_PANEL") and not self.didPreview then
			self.didPreview = true
			assert(refs.trimTimeline and refs.preview.playerItem == self.trimPreview,
				"Trim must display the original clip in the inline player")
			assert(refs.trimTimeline.file == self.trimming.file, "The filmstrip samples the selected source")
			local native = require("UIKitNative")
			local beforeStart, beforeEnd = self.trimming.start, self.trimming.finish
			native._testTrimAdjust(refs.trimTimeline, "start", 1)
			native._testTrimAdjust(refs.trimTimeline, "end", -1)
			assert(self.trimming.start > beforeStart and self.trimming.finish < beforeEnd,
				"Both native trim handles must commit their changes to the clip")
			refs.preview.position = self.trimming.duration / 2
			native._timerAfter(0.6, function()
				assert(refs.trimTimeline.loadedFrameCount == 8, "The filmstrip must sample all eight frames")
				assert(math.abs(refs.trimTimeline.time - self.trimming.duration / 2) < 0.1,
					"The trim playhead must follow the player after seeking")
				report("Trim preview ready")
				require("ns")._captureInternal()
			end)
		elseif self.preview and not self.trimming and self.filterThumbnails and not self.didPreview then
			self.didPreview = true
			assert(refs.preview.playerItem == self.preview, "The inline player must own the latest composition")
			if not self.showsFilters then
				assert(refs.timeline and refs.timeline.player,
					"The movie filmstrip and playhead must share the player")
			end
			local data = self.template.bindings
			assert(#data.filters == 24 and data.filters[#data.filters].id == "walden", "The whole Orion catalog must be available")
			for _, filter in ipairs(data.filters) do
				assert(filter.thumbnail, "Missing thumbnail for " .. filter.title)
			end
			assert(data.rows[1].thumbnail ~= "", "The clip thumbnail must be generated")
			if os.getenv("CLIPJOIN_PREVIEW") then
				if not self.showsFilters then self.template.actions.timeline(1) end
				local current = self.template.refs
				local scrub = require("UIKitNative")._testMovieScrub
				if current.timeline then
					local spacing = tonumber(self.resources.timelineSpacing)
					assert(current.timeline.spacing == spacing, "The native timeline must receive the template spacing")
					local first = data.rows[1]
					local cut = scrub(current.timeline, first.duration, -spacing / 2, true)
					assert(math.abs(cut - first.duration) < 0.0001,
						("The middle of the clip gap must seek to the cut (%.4f, expected %.4f)"):format(cut, first.duration))
					local insideFirst = first.duration * (first.width - 1) / first.width
					assert(math.abs(scrub(current.timeline, first.duration, -spacing - 1, true) - insideFirst) < 0.0001,
						"The width of the gap must match the configured spacing")
					local total = 0
					for _, row in ipairs(data.rows) do total = total + row.duration end
					for _, position in ipairs({0, total, total / 2, 1.5}) do
						assert(math.abs(scrub(current.timeline, position, 0, true) - position) < 0.05,
							"Timeline positions must round-trip through the centered playhead")
					end
				else
					current.preview.position = 1.5
				end
				require("UIKitNative")._timerAfter(0.5, function()
					if current.timeline then
						assert(math.abs(current.timeline.time - 1.5) < 0.1,
							"The player must reach the latest scrub target before dragging ends")
						scrub(current.timeline, 1.5)
					end
					report("Preview ready")
					require("ns")._captureInternal()
				end)
			else
				local preview, timeline = refs.preview, refs.timeline
				local previewFrame, toolsFrame = geometry(preview), geometry(refs.editingTools)
				self.template.actions.export()
				local exporting = self.template.refs
				local overlay, scrim = exporting.activityOverlay, exporting.activityScrim
				assert(overlay and exporting.preview == preview and exporting.timeline == timeline,
					"Export overlays the retained preview and timeline")
				assert(geometry(exporting.preview) == previewFrame and geometry(exporting.editingTools) == toolsFrame,
					"Export must preserve the layout of the preview and tools")
				require("UIKitNative")._timerAfter(0, function()
					if self.template.refs.activityOverlay ~= overlay then return end
					local size = overlay.frame.size
					local toolbarY = size.height - self.resources.touchTarget / 2
					assert(require("UIKitNative")._hitTestTarget(overlay, scrim,
						size.width / 2, toolbarY), "The activity overlay must block touches on the tools")
				end)
			end
		end
		return view, refs
	end
	return window
end

return Smoke
