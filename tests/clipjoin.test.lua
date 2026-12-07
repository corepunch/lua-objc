_G.__headless = true

local t = require("TestKit")
local Model = require("data.model")
local Clips = require("apps.clipjoin.Model")
local Controller = require("apps.clipjoin.Controller")
local Localization = require("apps.clipjoin.helpers.Localization")
local Time = require("apps.clipjoin.helpers.Time")
local xml = require("ui.xml")

-- The macOS headless runner cannot load the UIKit compositor.
local native = assert(io.open("src/uikit/video_editing.m"))
local compositor = native:read("*a")
native:close()
t.expect(compositor:find("MAX(canvas.width / bounds.size.width, canvas.height / bounds.size.height)", 1, true),
	"The shared preview and export transform covers both canvas edges")
t.expect(compositor:find("size.width * canvas.height != size.height * canvas.width", 1, true),
	"Tracks with any aspect-ratio mismatch must render the crop")

local root = "apps/clipjoin/"
local plist = assert(io.open(root .. "Info.plist"))
local settings = plist:read("*a")
plist:close()
for _, key in ipairs({"UISupportedInterfaceOrientations", "UISupportedInterfaceOrientations~ipad"}) do
	t.expect(settings:match("<key>" .. key .. "</key>%s*<array>%s*<string>UIInterfaceOrientationPortrait</string>%s*</array>"),
		"Only portrait is declared for " .. key)
end
local resources = xml.loadResources(root .. "resources.xml")
local window = xml.describeFile(root .. "views/layouts/Window.etlua", {}).source
t.expect(window:find('statusBarHidden="true"', 1, true), "Status icons do not cover the movie")
t.expect(window:find('ignoresSafeArea="top" safeAreaPadding="bottom"', 1, true),
	"Video reaches the display edge while tools clear the home indicator")
local toolsHeight = resources.timelineHeight + resources.touchTarget + 2 * resources.timelineMargin
t.assertEqual(tonumber(resources.timelineHeight), 52, "Editing strips share a 52-point height")
t.assertEqual(tonumber(resources.timelineMargin), 10, "Editing strips have 10 points of space on either side")
local clipStrip = xml.describeFile(root .. "views/components/Timeline.etlua", {resources = resources, t = Localization.new({"en"}), formatLabel = "9:16"})
local movieTimeline = xml.render(assert(clipStrip.source:match("<MovieTimeline.-/>")), {resources = resources},
	{MovieTimeline = function(props) return props end})
t.assertEqual(movieTimeline.spacing, 3, "The timeline passes its clip spacing to UIKit")
for _, screen in ipairs({{390, 844}, {393, 852}, {440, 956}}) do
	t.expect(screen[2] - 34 - toolsHeight >= screen[1] * 16 / 9,
		"The full portrait canvas fits above the tools and home indicator")
end
local picked, prepared, presented
local controller = Controller.new({
	filters = {{id = "original", title = "Original"}, {id = "aden", title = "Aden"}, {id = "moon", title = "Moon"}},
	filterThumbnails = function(source, finish)
		finish({moon = "/tmp/" .. source .. "-moon.jpg"})
	end,
	pick = function(callback)
		picked = callback
	end,
	prepare = function(rows, look, muted, exporting, callback, ratio)
		prepared = {ratio = ratio, rows = rows, look = look, muted = muted, exporting = exporting, finish = callback}
	end,
	present = function(result) presented = result end,
})
local data, editorSource, closePrompt
local function editorContent()
	return assert(editorSource:match('(<VStack id="editorContent".-\n\t</VStack>)'))
end
local function assertOverlay(id, expectedContent)
	t.assertEqual(editorContent(), expectedContent, "Status leaves the editor content unchanged")
	t.expect(editorSource:find('id="' .. id .. '"', 1, true) > editorSource:find(expectedContent, 1, true),
		"Status is layered above the editor")
end
local function assertStrip(id)
	local toolsStart = assert(editorSource:find('id="editingTools"', 1, true))
	local stripStart = assert(editorSource:find('id="' .. id .. '"', toolsStart, true))
	local stripEnd = assert(editorSource:find('>', stripStart, true))
	t.expect(editorSource:sub(toolsStart, stripStart):find('paddingTop="@timelineMargin" spacing="@timelineMargin"', 1, true),
		id .. " uses the shared margins")
	t.expect(editorSource:sub(stripStart, stripEnd):find('height="@timelineHeight"', 1, true),
		id .. " uses the shared strip height")
end
controller.confirm = function(prompt) closePrompt = prompt end
controller.template = {
	update = function(_, nextData)
		data = nextData
		data.resources = resources
		local description = xml.describeFile(root .. "views/pages/Editor.etlua", data)
		xml.validateActions(description)
		editorSource = description.source
	end,
}
Model.bound(controller.store, function() controller:draw() end)()
t.assertEqual(#data.rows, 0, "Empty editor")

local emptyContent = editorContent()
data.actions.photos()
t.assertEqual(editorContent(), emptyContent, "The picker keeps the empty editor in place")
t.expect(not editorSource:find('id="activityOverlay"', 1, true), "Import does not present a loading screen")
picked({{file = "portrait", name = 'Portrait <1> & "2"', duration = 5, thumbnail = "/tmp/portrait.jpg"},
	{file = "landscape", name = "Landscape", duration = 3, thumbnail = "/tmp/landscape.jpg"}}, "One item could not be imported.")
t.assertEqual(#data.rows, 2, "Keeps successfully imported clips")
t.assertEqual(data.message, "One item could not be imported.", "Partial import reports error")
t.assertEqual(data.length, "0:08.0", "Total is the sum of clips")
t.assertEqual(data.rows[1].thumbnail, "/tmp/portrait.jpg", "Rows display their own video frame")
t.assertEqual(data.pendingRatio, nil, "Import opens the editor directly")
t.assertEqual(prepared.ratio, 9 / 16, "Import defaults to portrait")
t.expect(editorSource:find('maximumPreviewCrop="@maximumPreviewCrop"', 1, true), "The player opts into bounded crop-to-fill")
local crop = tonumber(resources.maximumPreviewCrop)
t.expect(crop >= 1 - (440 * 16 / 9) / (956 - 34 - toolsHeight) and crop < 0.1,
	"Fill the narrow bars on a large phone without substantially cropping wider formats")
t.assertEqual(data.filters[3].thumbnail, "/tmp/portrait-moon.jpg", "Filter tiles are based on the opening clip")
t.assertEqual(prepared.exporting, false, "Import prepares the inline preview")
t.expect(editorSource:find('id="preview" maxWidth="infinity" maxHeight="infinity"', 1, true), "Preview fills the space above tools")
t.expect(editorSource:find('id="filtersButton"', 1, true) > editorSource:find('id="preview"', 1, true),
	"Filters sits in the bottom toolbar")
t.expect(editorSource:find('id="audioButton"', 1, true) > editorSource:find('id="preview"', 1, true),
	"Audio sits in the bottom toolbar")
local controls = assert(editorSource:find('id="movieControls"', 1, true))
assertStrip("timeline")
t.expect(editorSource:find('<MovieTimeline id="timeline" onChange="timeline" maxWidth="infinity"', 1, true) < controls,
	"The filmstrip has its own full-width row")
for _, item in ipairs({'id="addVideos"', 'systemImage="scissors"', 'text="0:08.0"', 'id="exportButton"'}) do
	t.expect(editorSource:find(item, 1, true) > controls, item .. " belongs to the bottom controls")
end
t.expect(not editorSource:find('title="Export"', 1, true), "Export uses only the share symbol")
local originalPreview = prepared.finish

data.actions.timeline(2, 1)
t.assertEqual(prepared.ratio, 9 / 16, "Moving clips preserves the project format")
data.actions.formats()
assertStrip("formatStrip")
local _, tiles = editorSource:gsub('src="/tmp/landscape.jpg"', "")
t.assertEqual(tiles, 3, "Each format shows the opening frame")
local _, filledTiles = editorSource:gsub('<Image src="/tmp/landscape%.jpg" resizable="true" contentMode="fill"', "")
t.assertEqual(filledTiles, 3, "Each format tile fills its frame with the opening clip")
data.actions.landscape()
t.assertEqual(data.ratio, 9 / 16, "Trying a format preserves the edit")
data.actions.resume()
t.assertEqual(prepared.ratio, 9 / 16, "Cancel restores preview")
data.actions.formats()
data.actions.square()
data.actions.applyFormat()
t.assertEqual(prepared.ratio, 1, "Square uses equal dimensions")
data.actions.formats()
data.actions.landscape()
data.actions.applyFormat()
t.assertEqual(data.rows[1].id, 2, "Native timeline move changes movie order")
t.expect(editorSource:find('id="preview" maxWidth="infinity" maxHeight="infinity"', 1, true), "Preview fills the space above tools")
t.assertEqual(data.rows[2].name, nil, "The filmstrip does not use clip filenames")
t.assertEqual(data.filters[3].thumbnail, "/tmp/landscape-moon.jpg", "Reorder updates filter thumbnails")
data.actions.timeline(2)
t.assertEqual(data.trim, nil, "Selection alone does not open trim")
data.actions.editClip()
assertStrip("trimTimeline")
t.assertEqual(controller.trimMoviePosition, 3, "Remembers the clip position in the movie")
t.assertEqual(controller.seekRequest, 0, "Opening trim seeks within the source clip")
t.assertEqual(prepared.rows[1].finish, 5, "Trim preview loads the complete source clip")
t.assertEqual(prepared.ratio, 16 / 9, "Trim preview uses the same canvas as the landscape edit")
t.expect(editorSource:find('id="preview" maxWidth="infinity" maxHeight="infinity"', 1, true), "Preview fills the space above tools")
local sourcePreview = prepared.finish
data.actions.setTrimRange(2, 1)
t.assertEqual(data.trim.start, 2, "Trims start")
t.assertEqual(data.trim.finish, 2.1, "Keeps a nonempty clip")
t.assertEqual(Clips:ordered()[1].finish, 3, "Preserves adjacent clip")
data.actions.resetTrim()
t.assertEqual(data.trim.finish, 5, "Restores the original range")
data.actions.doneTrim()
sourcePreview("late trim item")
t.assertEqual(controller.trimPreview, nil, "A late trim preview cannot replace the movie")

t.assertEqual(data.showsFilters, false, "The editor starts with the filter strip closed")
data.actions.toggleFilters()
assertStrip("thumbnailStrip")
t.expect(editorSource:find('horizontal="true" vertical="false" maxWidth="infinity" height="@timelineHeight"', 1, true),
	"Filters scroll across the full width at timeline height")
t.expect(editorSource:find('id="thumbnailStrip"', 1, true) < editorSource:find('action="doneFilters"', 1, true),
	"Filter tiles occupy the timeline row above the controls")
t.assertEqual(data.showsFilters, true, "The filter tool opens the filter strip")
data.actions.moon()
t.assertEqual(data.selectedFilter, "Moon", "The panel names the current filter")
t.assertEqual(data.filters[3].selected, true, "Shows the selected look")
t.assertEqual(prepared.look, "moon", "Selecting a look refreshes the inline preview")
prepared.finish("current")
originalPreview("outdated")
t.assertEqual(controller.preview, "current", "Late results cannot change the current preview")
data.actions.doneFilters()
t.assertEqual(data.showsFilters, false, "Done closes the strip")
t.assertEqual(data.selectedFilter, "Moon", "Closing the strip keeps the chosen filter")
local loadedContent = editorContent()
data.actions.photos()
t.assertEqual(editorContent(), loadedContent, "Import keeps the current editor in place")
t.expect(not editorSource:find('id="activityOverlay"', 1, true), "Adding clips does not present a loading screen")
picked(nil, "Import failed")
assertOverlay("messageOverlay", loadedContent)
data.actions.toggleAudio()
local exportContent = editorContent()
data.actions.export()
assertOverlay("activityOverlay", exportContent)
t.assertEqual(prepared.rows[1].file, "landscape", "Exports in editor order")
t.assertEqual(prepared.look, "moon", "Applies one filter to the whole movie")
t.assertEqual(prepared.muted, true, "Passes mute to the movie service")
t.assertEqual(prepared.ratio, 16 / 9, "Export uses the chosen format")
t.assertEqual(prepared.exporting, true, "Export requests a file")
prepared.finish(nil, "Export failed")
t.assertEqual(data.message, "Export failed", "Export failure returns to the editor")
assertOverlay("messageOverlay", exportContent)
data.actions.export()
assertOverlay("activityOverlay", exportContent)
prepared.finish("movie")
t.assertEqual(presented, "movie", "Presents exported movie")
t.assertEqual(data.exported, true, "Offers to share the same file")
t.expect(not editorSource:find('id="activityOverlay"', 1, true), "Successful export closes the overlay")
data.actions.timeline(1)
data.actions.editClip()
data.actions.deleteTrimmedClip()
t.assertEqual(data.exported, false, "An edit invalidates the previous output")
t.assertEqual(#Clips:ordered(), 1, "Removes the chosen clip")
data.actions.timeline(1)
data.actions.editClip()
data.actions.deleteTrimmedClip()
t.assertEqual(#data.rows, 0, "Removing all clips returns to empty")
data.actions.photos()
picked({{file = "wide", duration = 5}})
t.assertEqual(data.ratio, 9 / 16, "Each new project starts in portrait")
data.actions.formats()
t.expect(editorSource:find('name="film"', 1, true), "Missing stills keep the format silhouettes")
data.actions.square()
data.actions.applyFormat()
data.actions.photos()
picked({{file = "additional", duration = 2}})
t.assertEqual(data.ratio, 1, "Adding clips preserves the chosen format")
t.assertEqual(data.pendingRatio, nil, "Adding clips returns to the editor")
local pendingPreview = prepared.finish
data.actions.closeProject()
t.assertEqual(#data.rows, 2, "Requesting close preserves the edit until confirmed")
closePrompt.action()
t.assertEqual(#data.rows, 0, "Confirming close returns to the import screen")
t.assertEqual(data.muted, false, "Closing resets audio for the next project")
pendingPreview("outdated")
t.assertEqual(controller.preview, nil, "A closed project's preview cannot return")
t.assertEqual(Time.short(59.99), "1:00.0", "Rounding carries into minutes")

os.exit(t.summary() and 0 or 1)
