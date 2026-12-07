_G.__headless = true
local t = require("TestKit")
local Model = require("data.model")
local Controller = require("apps.clipjoin.Controller")
local Overlays = require("apps.clipjoin.helpers.Overlays")
local xml = require("ui.xml")
local picked, prepared, binding, description
local app = Controller.new({
	filters = {{id = "original", title = "Original"}},
	filterThumbnails = function(_, done) done({}) end,
	pick = function(done) picked = done end,
	prepare = function(_, _, _, exporting, done, ratio, overlays)
		prepared = {exporting = exporting, done = done, ratio = ratio, overlays = overlays}
	end,
	present = function() end,
})
app.template = {
	refs = {preview = {frame = {size = {width = 390, height = 700}}}},
	update = function(_, data)
		binding = data
		data.resources = app.resources
		description = xml.describeFile("apps/clipjoin/views/pages/Editor.etlua", data)
		xml.validateActions(description)
	end,
}
local function doAction(key, ...)
	binding.actions[key](...)
end
Model.bound(app.store, function() app:draw() end)()
doAction("photos")
picked({{file = "portrait", duration = 5, thumbnail = "/tmp/test.jpg"}})
doAction("overlays")
t.expect(description.source:find('id="timeline"', 1, true), "Keep movie timeline in empty overlay chooser")
doAction("newOverlayText")
t.expect(description.source:find('id="overlayTextField"', 1, true), "Show text entry in strip")
local before = prepared
doAction("overlayTextChanged", " \t ")
doAction("saveOverlayText")
t.expect(prepared == before, "Empty text does not change movie")
doAction("overlayTextChanged", "  Dinner & drinks!  ")
doAction("saveOverlayText")
t.assertEqual(prepared.overlays[1].text, "Dinner & drinks!", "Normalize active text")
t.expect(description.source:find('id="overlayDragSurface"', 1, true), "Place against preview")
t.expect(description.source:find('id="overlayPlacementStrip"', 1, true), "Keep placement controls in strip")
t.assertEqual(prepared.overlays[1].kind, "text")
before = prepared.overlays
doAction("moveOverlayLeft")
t.expect(prepared.overlays[1].x < before[1].x, "Preview input snapshot does not mutate")
before = prepared.overlays
doAction("dragOverlay", {state = "ended", translation = {x = 49, y = 55}})
t.expect(prepared.overlays[1].x > before[1].x and prepared.overlays[1].y > before[1].y, "Drag follows display movement")
before = prepared.overlays
doAction("growOverlay")
t.expect(prepared.overlays[1].size > before[1].size, "Grow sends changed size to preview")
doAction("backToOverlays")
doAction("newOverlaySticker")
t.expect(description.source:find('id="overlayStickerStrip"', 1, true), "Sticker catalog has its own strip")
doAction("sticker_sparkles")
t.assertEqual(prepared.overlays[2].text, "✨")
t.assertEqual(prepared.overlays[2].kind, "sticker")
doAction("editOverlay")
doAction("sticker_heart")
t.assertEqual(prepared.overlays[2].text, "❤️", "Replace sticker rather than adding one")
doAction("backToOverlays")
doAction("chooseOverlay_1")
doAction("editOverlay")
doAction("overlayTextChanged", "Weekend memories")
doAction("overlayTextCommand", "submit")
t.assertEqual(prepared.overlays[1].text, "Weekend memories", "Return saves text")
doAction("doneOverlays")
doAction("export")
t.expect(prepared.exporting and #prepared.overlays == 2, "Export receives both visible overlays")
prepared.done(nil)
doAction("overlays")
doAction("chooseOverlay_1")
doAction("deleteOverlay")
t.assertEqual(#prepared.overlays, 1, "Deleted overlays are omitted from next render")
t.assertEqual(Overlays.cleanText(("雪"):rep(80)):len(), 64 * 3, "Unicode over-limit caption trims at character boundary")
local width, height = Overlays.displaySize(390, 844, 1, 0.08)
t.assertEqual(width, 390, "Square drag width")
t.assertEqual(height, 390, "Square drag height")
local book = Overlays.new()
for _ = 1, Overlays.limit do t.expect(book:add("text", "Hello") ~= nil) end
t.expect(book:add("text", "Overflow") == nil, "Avoid unbounded overlay render load")
os.exit(t.summary() and 0 or 1)
