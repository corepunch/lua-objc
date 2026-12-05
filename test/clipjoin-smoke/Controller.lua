-- Launch in the bundled UIKit runtime with two local fixture paths.
local Controller = require("apps.clipjoin.Controller")
local Smoke = {}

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
		pick = function(_, done)
			native._loadVideoFiles({assert(os.getenv("CLIPJOIN_FIRST")), assert(os.getenv("CLIPJOIN_SECOND"))}, done)
		end,
		prepare = function(clips, look, muted, exporting, done)
			native._prepareVideo(clips, look, muted, exporting, function(result, error)
				if error then report(error) end
				done(result, error)
			end)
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
	return setmetatable({app = app}, {__index = Smoke})
end

function Smoke:createWindow()
	local app = self.app
	local window = app:createWindow()
	app.template.actions.photos()
	local originalDraw = app.draw
	function app:draw()
		local view, refs = originalDraw(self)
		if self.message then
			report(self.message)
		end
		if not self.busy and self.template.actions.selectClip and not self.didTest then
			self.didTest = true
			require("UIKitNative")._testReorderMove(refs.clips, 2, 1)
			self.template.actions.selectClip(nil, 2)
			self.template.actions.startTrim(0.25)
			self.template.actions.doneTrim()
			self.template.actions[os.getenv("CLIPJOIN_FILTER") or "moon"]()
		elseif self.preview and self.filterThumbnails and not self.didPreview then
			self.didPreview = true
			assert(refs.preview.playerItem == self.preview, "The inline player must own the latest composition")
			assert(refs.clips, "The native clip list must remain beside the inline player")
			local data = self.template.bindings
			assert(#data.filters == 24 and data.filters[#data.filters].id == "walden", "The whole Orion catalog must be available")
			for _, filter in ipairs(data.filters) do
				assert(filter.thumbnail, "Missing thumbnail for " .. filter.title)
			end
			assert(data.rows[1].thumbnail ~= "", "The clip thumbnail must be generated")
			if os.getenv("CLIPJOIN_PREVIEW") then
				report("Preview ready")
				require("ns")._captureInternal()
			else
				self.template.actions.export()
			end
		end
		return view, refs
	end
	return window
end

return Smoke
