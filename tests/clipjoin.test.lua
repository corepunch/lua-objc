_G.__headless = true

local t = require("TestKit")
local Model = require("data.model")
local Clips = require("apps.clipjoin.Model")
local Controller = require("apps.clipjoin.Controller")
local Difference = require("ui.reorder").Difference
local Time = require("apps.clipjoin.helpers.Time")
local xml = require("ui.xml")

local root = "apps/clipjoin/"
local resources = xml.loadResources(root .. "resources.xml")
local picked, prepared, presented
local controller = Controller.new({
	filters = {{id = "original", title = "Original"}, {id = "aden", title = "Aden"}, {id = "moon", title = "Moon"}},
	filterThumbnails = function(source, finish)
		finish({moon = "/tmp/" .. source .. "-moon.jpg"})
	end,
	pick = function(source, callback)
		t.assertEqual(source, "photos", "Import uses the chosen picker")
		picked = callback
	end,
	prepare = function(rows, look, muted, exporting, callback)
		prepared = {rows = rows, look = look, muted = muted, exporting = exporting, finish = callback}
	end,
	present = function(result) presented = result end,
})
local data
controller.template = {
	update = function(_, nextData)
		data = nextData
		data.resources = resources
		xml.validateActions(xml.describeFile(root .. "views/pages/Editor.etlua", data))
	end,
}
Model.bound(controller.store, function() controller:draw() end)()
t.assertEqual(#data.rows, 0, "Empty editor")

data.actions.photos()
t.assertEqual(data.busy, "Importing videos…", "Shows loading during import")
picked({{file = "portrait", name = 'Portrait <1> & "2"', duration = 5, thumbnail = "/tmp/portrait.jpg"},
	{file = "landscape", name = "Landscape", duration = 3, thumbnail = "/tmp/landscape.jpg"}}, "One item could not be imported.")
t.assertEqual(#data.rows, 2, "Keeps successfully imported clips")
t.assertEqual(data.message, "One item could not be imported.", "Partial import reports error")
t.assertEqual(data.length, "0:08.0", "Total is the sum of clips")
t.assertEqual(data.rows[1].thumbnail, "/tmp/portrait.jpg", "Rows display their own video frame")
t.assertEqual(data.filters[3].thumbnail, "/tmp/portrait-moon.jpg", "Filter tiles are based on the opening clip")
t.assertEqual(prepared.exporting, false, "Import prepares the inline preview")
local originalPreview = prepared.finish

data.actions.reorder(Difference.new():move(2, 1))
t.assertEqual(data.rows[1].name, "Landscape", "Native list move changes movie order")
t.assertEqual(data.filters[3].thumbnail, "/tmp/landscape-moon.jpg", "Reorder updates filter thumbnails")
data.actions.selectClip(nil, 2)
data.actions.startTrim(2)
data.actions.endTrim(1)
t.assertEqual(data.trim.start, 2, "Trims start")
t.assertEqual(data.trim.finish, 2.1, "Keeps a nonempty clip")
t.assertEqual(Clips:ordered()[1].finish, 3, "Preserves adjacent clip")
data.actions.resetTrim()
t.assertEqual(data.trim.finish, 5, "Restores the original range")
data.actions.doneTrim()

data.actions.moon()
t.assertEqual(data.filters[3].selected, true, "Shows the selected look")
t.assertEqual(prepared.look, "moon", "Selecting a look refreshes the inline preview")
prepared.finish("current")
originalPreview("outdated")
t.assertEqual(controller.preview, "current", "Late results cannot change the current preview")
data.actions.mute(true)
data.actions.export()
t.assertEqual(prepared.rows[1].file, "landscape", "Exports in editor order")
t.assertEqual(prepared.look, "moon", "Applies one filter to the whole movie")
t.assertEqual(prepared.muted, true, "Passes mute to the movie service")
t.assertEqual(prepared.exporting, true, "Export requests a file")
prepared.finish(nil, "Export failed")
t.assertEqual(data.message, "Export failed", "Export failure returns to the editor")
data.actions.export()
prepared.finish("movie")
t.assertEqual(presented, "movie", "Presents exported movie")
t.assertEqual(data.exported, true, "Offers to share the same file")
data.actions.removeClip(1)
t.assertEqual(data.exported, false, "An edit invalidates the previous output")
t.assertEqual(#Clips:ordered(), 1, "Removes the chosen clip")
data.actions.removeClip(1)
t.assertEqual(#data.rows, 0, "Removing all clips returns to empty")
t.assertEqual(Time.short(59.99), "1:00.0", "Rounding carries into minutes")

os.exit(t.summary() and 0 or 1)
