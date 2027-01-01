_G.__headless = true
local t = require("TestKit")
local xml = require("ui.xml")
local Compression = require("apps.photos.controllers.Compression")
local Controller = require("apps.photos.Controller")

local LiveBatch = require("apps.photos.services.LiveBatch")
local Model = require("data.model")
local Sessions = require("apps.photos.models.Session")
local Store = require("apps.photos.Store")
local StorageCard = require("apps.photos.helpers.StorageCard")
local tempFiles = {}
local function fixture()
    local calls = { prepared = {}, discarded = {}, deleted = {} }
    local app = {
        t = function(key, ...)
            local args = { ... }
            return (key:gsub("%%(%d+)%$@", function(index) return tostring(args[tonumber(index)]) end))
        end,
        size = function(bytes) return bytes and bytes .. " B" or "—" end,
        exactSize = function(bytes) return bytes .. " bytes" end,
        duration = function() return "1:03" end,
    }
    app.ns = { zoomImage = function(image, scale) calls.zoom = { image, scale } end }
    app.photos = {
        supports = function(id) return id ~= "raw" and id ~= "live" end,
        available = function(ids) return ids[1] ~= calls.missing end,
        prepare = function(id, _, preset, callback, item)
            local request = { id = id, preset = preset, emit = callback, item = item }
            calls.prepared[#calls.prepared + 1] = request
            return function() request.cancelled = true end
        end,
        save = function(copies, callback) calls.save = { copies = copies, finish = callback } end,
        delete = function(ids, callback, items, copies, requireStills)
            calls.deleted[#calls.deleted + 1] = { ids = ids, items = items, copies = copies, requireStills = requireStills }
            if calls.defer then calls.complete = callback else callback(true) end
        end,
        discard = function(path) calls.discarded[#calls.discarded + 1] = path end,
        preview = function(path) calls.preview = path end,
        play = function(id) calls.played = id end,
        playCopy = function(path) calls.played = path end,
    }
    app.photos.liveDirectory = function() return "/unused" end
    app.photos.restoreStill = function(name) return name end
	function app.photos.beginLiveWork(title, subtitle, done, total, event)
		assert(not calls.work)
		calls.work = {title = title, subtitle = subtitle, done = done, total = total, event = event}
	end
	function app.photos.liveProgress(done)
		assert(done > calls.work.done and done <= calls.work.total)
		calls.work.done = done
	end
	function app.photos.endLiveWork(success)
		assert(calls.work)
		calls.work, calls.workSucceeded = nil, success
	end
    function app:liveBatch()
        if not calls.path then
            calls.path = os.tmpname()
            os.remove(calls.path)
            table.insert(tempFiles, calls.path)
        end
        local journal = LiveBatch.new(self.photos)
        journal.path = calls.path
        return journal
    end
    app.ns.reloadGrid = function(_, counts) calls.reviewCount = counts[1] end
    function app:push(title, template, close)
        local screen = { title = title, template = template, refs = { originalPhoto = {} } }
        calls.screen = screen
        function screen:update(data) self.data = data end
        function screen:child(ref, name)
            t.assertEqual(ref, self.template == "pages/Detail" and "detailProgress" or "batchProgress")
            t.assertEqual(name, "components/CompressionCard")
            self.progress = { template = name, update = self.update, isDisposed = function() return false end }
            return self.progress
        end
        function screen:toolbar(_, symbol) self.symbol = symbol end
        function screen:scrollTo(id, target) calls.scroll = { id, target } end
        function screen:close() self.closed = true; close() end
        function screen:closeToRoot() self:close() end
        function screen:previewHeight(fraction) return 700 * fraction end
        return screen
    end
    function app:alert(title, message) calls.alert = { title, message } end
    function app:confirm(title, message, label, action) calls.confirm = { title, message, label, action } end
    Model.bind(Store())
    app.session, app.keptBoth = Sessions:current(), Controller.keptBoth
    function app:refresh() calls.refreshes = (calls.refreshes or 0) + 1 end
    function app:deleted(items, copies)
        calls.removed = items
        Controller.deleted(self, items, copies)
    end
    return app, calls
end

local function template(screen, expected)
    local description = xml.describeFile("apps/photos/views/" .. screen.template .. ".etlua", screen.data)
    xml.validateActions(description)
    if screen.data.reviewing then
        local header = xml.describeFile("apps/photos/views/sections/BatchHeader.etlua", screen.data)
        description.source = description.source .. header.source
    end
    t.expect(description.source:find(expected, 1, true) ~= nil, expected)
    return description.source
end

local app, calls = fixture()
local video = { id = "video", video = true, width = 3840, height = 2160, bytes = 100, favorite = true }
local screen = Compression.detail(app, video)
t.assertEqual(screen.symbol, "trash", "original can be deleted")
template(screen, 'id="prepareCopy"')
template(screen, 'id="posterLoading"')
screen.data.actions.poster("video", true)
t.expect(not template(screen, 'name="play.circle.fill"'):find("posterLoading", 1, true))
screen.data.actions.prepare()
t.assertEqual(calls.scroll[2], "compressionCard", "preparation brings its progress into view")
local videoRequest = calls.prepared[1]
t.assertEqual(videoRequest.item, video, "preparation carries selected source metadata")
template(screen, 'id="detailProgress"')
local preparing = screen.data
template(screen.progress, 'id="exportWaiting"')
template(screen.progress, 'id="exportSymbol"')
videoRequest.emit({ stage = "loading", progress = 0.6 })
t.assertEqual(screen.progress.data.card.value, "60%", "download progress")
template(screen.progress, "Downloading from iCloud")
template(screen.progress, 'id="exportFraction"')
videoRequest.emit({ stage = "encoding" })
template(screen.progress, 'id="exportWaiting"')
t.assertEqual(screen.progress.data.card.fraction, nil, "a new stage waits for a measured fraction")
videoRequest.emit({ stage = "encoding", progress = 0.2 })
videoRequest.emit({ stage = "loading", progress = 0.9 })
t.assertEqual(screen.progress.data.card.value, "20%", "late download progress does not override encoding")
t.assertEqual(screen.data, preparing, "progress leaves the preview and navigation bar untouched")
videoRequest.emit({ stage = "done", bytes = 95, path = "too-big" })
t.assertEqual(calls.discarded[1], "too-big", "a video needs at least ten percent savings")
t.expect(screen.data.result:find("Try 720p", 1, true) ~= nil, "quality prompt")
screen.data.actions.mode(1)
screen.data.actions.prepare()
t.assertEqual(calls.prepared[2].preset, 2, "second segment selects lower quality")
calls.prepared[2].emit({ stage = "done", bytes = 70, path = "smaller" })
local pending = template(screen, 'path="smaller"')
t.expect(pending:find('asset="video"', 1, true) and pending:find("posterLoading", 1, true),
	"the original stays visible while waiting for the copy")
screen.data.actions.poster("old-copy", true)
t.assertEqual(screen.data.copyReady, nil, "stale frames cannot reveal the copy")
screen.data.actions.compare(0)
t.expect(not template(screen, 'path="smaller"'):find("posterLoading", 1, true), "original is usable while copy loads")
screen.data.actions.poster("smaller", true)
t.assertEqual(screen.data.comparison, 0, "a late poster must not switch the selected version")
screen.data.actions.compare(1)
t.expect(not template(screen, 'path="smaller"'):find("posterLoading", 1, true))
screen.data.actions.preview()
t.assertEqual(calls.played, "smaller", "the comparison plays the copy")
screen.data.actions.compare(0)
template(screen, 'path="smaller"')
t.expect(screen.data.copyReady and screen.data.originalReady, "switching versions keeps both posters mounted")
t.assertEqual(screen.data.attributes, "4K  ·  1:03  ·  ♥", "original preview restores metadata")
screen.data.actions.save()
local savingCopy = template(screen, 'text="Saving to Photos…"')
t.expect(not savingCopy:find('id="saveCopy"', 1, true), "saving replaces the single-copy action")
calls.save.finish(nil, "full")
t.assertEqual(calls.alert[1], "Copy Not Saved", "save failures use the original alert")
screen.data.actions.save()
calls.save.finish({ "copy-id" })
t.expect(screen.data.saved, "successful save is shown separately")
t.expect(screen.data.height < preparing.height, "the saved result makes room for the consequences of replacement")
t.assertEqual(calls.scroll[2], "bottom", "reveal the replacement notice even below a tall preview")
local result = template(screen, 'action="replace"')
t.expect(result:find("Favorites", 1, true) and result:find("Recently Deleted", 1, true))
t.expect(result:find("You can free up 30 B", 1, true) and result:find("Go back to keep both versions.", 1, true))
t.expect(not result:find('action="done"', 1, true) and not result:find('action="delete"', 1, true))
t.assertEqual(app.session.saved, 0, "saving a new copy alone frees no space")
calls.defer = true
screen.data.actions.replace()
screen.data.actions.replace()
t.assertEqual(#calls.deleted, 1, "only one replacement is submitted while Photos asks for confirmation")
t.expect(not calls.confirm and not template(screen, "Replacing Original…"):find('action="replace"', 1, true))
calls.complete(false)
template(screen, "Both versions are still in Photos.")
t.expect(not screen.closed and not calls.removed and app.session.saved == 0)
screen.data.actions.replace()
calls.complete(false, "Deletion unavailable")
template(screen, "Deletion unavailable")
t.assertEqual(app.session.saved, 0)
screen.data.actions.replace()
calls.complete(true)
calls.complete(true)
t.assertEqual(app.session.saved, 30, "a completed replacement counts only the difference and only once")
t.assertEqual(calls.refreshes, 1)
t.assertEqual(calls.deleted[1].copies[1], "copy-id", "PhotoKit rechecks the verified copy before deletion")
t.assertEqual(calls.deleted[1].items[1], video, "deletion receives source metadata")
t.assertEqual(calls.removed[1], video, "library is refreshed after deletion")
t.assertEqual(calls.discarded[2], "smaller", "temporary copy is removed when detail closes")

local preview = Compression.detail(app, video, true)
t.assertEqual(preview.data.size, "100 bytes", "preview only shows exact bytes")
t.expect(preview.symbol == nil and not preview.data.canPrepare, "preview only has no destructive or editing actions")

local app, calls = fixture()
local photo = { id = "photo", width = 4000, height = 3000, bytes = 500 }
local photoDetail = Compression.detail(app, photo)
photoDetail.data.actions.preview()
t.assertEqual(calls.zoom[1], photoDetail.refs.originalPhoto)
t.assertEqual(calls.zoom[2], 5)
photoDetail:close()
local raw = { id = "raw", bytes = 700 }
local batch = Compression.batch(app, { raw, photo, video })
template(batch, 'id="batchQuality0"')
batch.data.actions.quality1()
batch.data.actions.prepare()
t.expect(#calls.prepared == 1 and calls.prepared[1].id == "photo", "batch skips unsupported files and prepares serially")
calls.prepared[1].emit({ stage = "done", bytes = 250, path = "photo-copy" })
t.assertEqual(calls.prepared[2].id, "video", "next batch file starts after completion")
local before = batch.data
calls.prepared[2].emit({ stage = "encoding", progress = 0.32 })
t.assertEqual(batch.progress.data.card.value, "32%")
t.assertEqual(batch.progress.data.card.skipped, "Skipped — 1")
t.assertEqual(batch.data, before, "progress updates leave the list mounted")
t.assertEqual(batch.progress.data.card.batch, "Processed 2 of 3", "progress shows the count without partial savings")
t.expect(not batch.data.reviewing and not calls.reviewCount, "preparation never mounts the full list")
batch.data.actions.open(1, 1)
t.assertEqual(calls.preview, nil, "prepared rows stay non-interactive until the batch finishes")
calls.prepared[2].emit({ stage = "error", code = "insufficientSavings" })
template(batch, "Copies ready · 1 · Skipped — 2")
t.assertEqual(calls.reviewCount, 1, "the native review list gets only completed copies")
batch.data.actions.open(1, 1)
t.assertEqual(calls.preview, "photo-copy", "prepared batch row opens the copy")
batch.data.actions.save()
calls.save.finish({ "photo" })
t.expect(batch.data.unverified and not batch.data.label, "a returned original ID is unverified")

local savedRequest = calls.save
batch.data.actions.save()
t.assertEqual(calls.save, savedRequest, "an ambiguous save cannot be repeated")
t.expect(not batch.data.saved and not batch.data.label)
template(batch, "Couldn’t verify saved copies")

local verifiedBatch = Compression.batch(app, { photo })
template(verifiedBatch, "Up to 2560 px")
verifiedBatch.data.actions.prepare()
calls.prepared[3].emit({ stage = "done", bytes = 250, path = "another-copy" })
t.assertEqual(verifiedBatch.data.stats.original, "500 B", "batch exposes original size")
t.assertEqual(verifiedBatch.data.stats.copy, "250 B", "batch exposes copy size")
t.assertEqual(verifiedBatch.data.stats.savings, "250 B", "batch exposes savings")
verifiedBatch.data.actions.save()
calls.save.finish({ "new-photo" })
template(verifiedBatch, 'action="replace"')
template(verifiedBatch, "You can free up 250 B")
t.assertEqual(verifiedBatch.data.replacement.label, "Replace Original")
verifiedBatch.data.actions.replace()
t.expect(not calls.confirm, "the inline warning precedes the system confirmation")
t.assertEqual(app.session.saved, 250, "the new session counts only this batch")
t.assertEqual(calls.deleted[1].copies[1], "new-photo", "saved batch identifiers reach the deletion transaction")
t.assertEqual(calls.deleted[1].ids[1], "photo", "batch deletion uses only successfully saved originals")

local live = { id = "live", live = true }
local liveDetail = Compression.detail(app, live)
template(liveDetail, "Make Still Photo")
liveDetail.data.actions.prepare()
local converting = calls.screen
local request = calls.prepared[4]
t.assertEqual(request.preset, 0, "Live Photo conversion starts immediately with still mode")
converting:close()
t.expect(request.cancelled, "closing cancels active preparation")
request.emit({ stage = "done", bytes = 50, path = "stale" })
t.assertEqual(calls.discarded[#calls.discarded], "stale", "a late completion after cancellation discards its temporary file")

local app, calls = fixture()
local single = Compression.detail(app, video)
single.data.actions.mode(1)
single.data.actions.prepare()
local running = calls.prepared[1]
template(single, 'id="stop"')
single.data.actions.stop()
t.expect(running.cancelled and not single.data.card and single.data.preset == 1)
single.data.actions.prepare()
running.emit({stage = "done", bytes = 60, path = "cancelled"})
t.assertEqual(calls.discarded[1], "cancelled")
t.expect(single.data.card and not single.data.copy)
calls.prepared[2].emit({stage = "done", bytes = 60, path = "ready"})
t.assertEqual(single.data.stats.ratio, 0.6)
single.data.actions.poster("ready", false)
local failed = template(single, 'name="play.circle.fill"')
t.expect(not failed:find("posterLoading", 1, true), "a failed poster ends loading and leaves playback available")
t.expect(failed:match('id="originalPhoto"[^>]-opacity="0"'), "a failed copy poster must not pass the original off as the copy")
single.data.actions.preview()
t.assertEqual(calls.played, "ready")
single.data.actions.save()
calls.save.finish({"video"})
t.expect(single.data.unverified and not single.data.saved)
single.data.actions.replace()
template(single, "Back to Library")
t.assertEqual(calls.confirm, nil, "unverified save cannot lead to deletion")
single:close()

local mixed = Compression.batch(app, {photo, video})
mixed.data.actions.prepare()
calls.prepared[3].emit({stage = "done", bytes = 240, path = "one"})
mixed.data.actions.stop()
t.expect(calls.prepared[4].cancelled and mixed.data.choosing and not mixed.data.reviewing)
t.assertEqual(calls.discarded[#calls.discarded], "one")
mixed.data.actions.prepare()
calls.prepared[5].emit({stage = "done", bytes = 240, path = "photo-copy"})
calls.prepared[6].emit({stage = "done", bytes = 60, path = "video-copy"})
t.assertEqual(mixed.data.stats.original, "600 B")
t.assertEqual(mixed.data.stats.copy, "300 B")
t.assertEqual(mixed.data.stats.savings, "300 B")
t.assertEqual(mixed.data.stats.percent, "−50%")
mixed.data.actions.open(1, 2)
t.assertEqual(calls.played, "video-copy")
mixed:close()
local still = Compression.batch(app, {live})
still.data.actions.stop()
t.expect(still.closed and calls.prepared[7].cancelled)

-- Exercise the button that the rendered batch actually binds, including UIKit's
-- enabled state. Only the native constructors are stand-ins.
local buttons = {}
package.loaded.UIKitNative = {
	_idiom = function() return "phone" end,
	_systemColor = function(color) return color end,
	_button = function(title, action, style)
		local button = {enabled = true, action = action, style = style}
		buttons[title] = button
		return button
	end,
}
local ui = assert(loadfile("lua/embedded/UIKit.lua"))()
local platform = setmetatable({platform = "UIKit", Button = ui.Button}, {
	__index = function() return function(props) return props end end,
})
local app, calls = fixture()
app.size = function(bytes) return ("%g GB"):format(bytes / 1e9) end
local stills = Compression.batch(app, {
	{id = "first", live = true, bytes = 10000000200},
	{id = "second", live = true, bytes = 7000000300},
	{id = "cloud", live = true, bytes = 1000},
})
calls.prepared[1].emit({stage = "done", bytes = 200, path = "first-still"})
calls.prepared[2].emit({stage = "done", bytes = 300, path = "second-still"})
calls.prepared[3].emit({stage = "loading", progress = 1})
local preparingStills = template(stills, 'action="stop"')
t.expect(not preparingStills:find("You can free up", 1, true) and not preparingStills:find('action="save"', 1, true))
local progress = template(stills.progress, "Processed 2 of 3")
t.expect(not progress:find("17 GB", 1, true), "even a completed iCloud download is not a ready batch")
stills.data.actions.save()
t.expect(not calls.save, "an unfinished batch cannot save a subset")
calls.prepared[3].emit({stage = "error"})
local function expectReady()
	template(stills, "You can free up 17 GB")
	buttons = {}
	xml.renderFile("apps/photos/views/pages/Batch.etlua", stills.data, platform)
	local button = buttons["Save Copies (2)"]
	t.expect(button and button.enabled and button.style == "borderedProminent" and button.action,
		"the first render with savings has a prominent, enabled Save button")
	return button.action
end
local tapSave = expectReady()
tapSave()
t.expect(calls.save and #calls.save.copies == 2, "the first tap saves both prepared copies immediately")
local saving = template(stills, 'text="Saving to Photos…"')
t.expect(saving:find('indeterminate="true"', 1, true) and saving:find("Saved 0 of 2", 1, true))
t.expect(not saving:find('action="save"', 1, true) and not saving:find('action="delete"', 1, true),
	"the pending transaction offers neither a second save nor deletion")
t.expect(not saving:find("You can free up", 1, true) and not saving:find("Review quality before saving", 1, true),
	"saving replaces the ready state")
local pendingSave = calls.save
tapSave()
t.assertEqual(calls.save, pendingSave, "repeated taps do not start a second transaction")
pendingSave.finish(nil, "full")
expectReady()()
calls.save.finish({"saved-first", "saved-second"})
local complete = template(stills, "Still photos saved without motion or sound · 2")
t.expect(complete:find("You can free up 17 GB", 1, true) and complete:find("Skipped — 1", 1, true))
t.expect(complete:find("Replace Originals (2)", 1, true) and not complete:find("Saving to Photos…", 1, true))
buttons = {}
xml.renderFile("apps/photos/views/pages/Batch.etlua", stills.data, platform)
local button = buttons["Replace Originals (2)"]
t.expect(button and button.enabled and button.style == "borderedProminent" and not buttons.Done)
button.action()
t.assertEqual(#calls.deleted[1].ids, 2, "skipped Live Photos are never replaced")
t.expect(calls.deleted[1].requireStills and stills.closed and not app.session.pendingConversion)
t.assertEqual(app.session.saved, 17000000000)
t.assertEqual(StorageCard.change(app, app.session.change), "Originals replaced · 17 GB saved")

do
    local app, calls = fixture()
    local batch = Compression.batch(app, {photo})
    batch.data.actions.prepare()
    calls.prepared[1].emit({stage = "done", bytes = 120, path = "ready"})
    batch.data.actions.save()
    calls.save.finish({"saved-copy"})
    calls.missing = "saved-copy"
    batch.data.actions.replace()
    local blocked = template(batch, "Back to Library")
    t.expect(not blocked:find('action="replace"', 1, true) and not blocked:find("You can free up", 1, true))
    t.assertEqual(#calls.deleted, 0, "recheck the saved copy before replacing the original")
    batch.data.actions.library()
    t.expect(batch.closed and not app.session.change)
end

local restartApp, replay = fixture()
local liveItems = {}
for i = 1, 103 do
	liveItems[i] = {id = "live" .. i, live = true, favorite = false, modified = i, bytes = 500}
end
local task = Compression.batch(restartApp, liveItems)
t.assertEqual(replay.work.total, 103)
for i = 1, 12 do replay.prepared[i].emit({stage = "done", bytes = 200, path = "still" .. i}) end
t.assertEqual(replay.work.done, 12)
task:close()
t.expect(not replay.work and replay.workSucceeded == false, "closing releases the background assertion")
t.expect(replay.prepared[13].cancelled and #replay.discarded == 0, "back retains prepared stills")
task = Compression.resume(restartApp)
t.assertEqual(replay.work.done, 12)
t.assertEqual(replay.prepared[14].id, "live13", "resume starts at the first unprocessed file")
for i = 13, 103 do replay.prepared[i + 1].emit({stage = "done", bytes = 200, path = "still" .. i}) end
template(task, "Save Copies (103)")
t.expect(not replay.work and replay.workSucceeded, "no background task while the user reviews the estimate")
task.data.actions.save()
t.assertEqual(replay.work.subtitle, "Saving to Photos…")
local function successfulPart(first, last)
	local ids = {}
	t.assertEqual(replay.save.copies[1].id, "live" .. first)
	for i = first, last do table.insert(ids, "saved" .. i) end
	replay.save.finish(ids)
end
successfulPart(1, 50)
t.assertEqual(replay.work.done, 50)
template(task, "Saved 50 of 103")
replay.save.finish(nil, "full")
t.expect(not replay.work and not replay.workSucceeded)
template(task, "Save Remaining (53)")
t.expect(template(task, "Couldn’t save"):find('text="full"', 1, true) and not replay.alert,
	"the error remains beside the active retry action without dimming the screen")
t.expect(not task.data.saved and not task.data.saving and #replay.discarded == 50)
task.data.actions.replace()
t.expect(not replay.confirm and #replay.deleted == 0, "partial saves cannot delete any originals")
task:close()
task = Compression.resume(restartApp)
template(task, "Save Remaining (53)")
t.assertEqual(#replay.prepared, 104, "relaunch after a failed save never prepares the stills again")
task.data.actions.save()
t.assertEqual(replay.work.done, 50)
local pending = replay.save
local visible = task.data
replay.work.event("background")
replay.work.event("suspend")
successfulPart(51, 100)
t.assertEqual(replay.save, pending, "expiration keeps the confirmed chunk and waits before starting another")
t.assertEqual(task.data, visible, "no hidden-screen updates while saving")
replay.work.event("foreground")
t.assertEqual(task.data.savingProgress, 100 / 103, "returning shows the last committed checkpoint")
replay.work.event("resume")
t.expect(replay.save ~= pending)
successfulPart(101, 103)
t.expect(not replay.work and replay.workSucceeded)
template(task, "Replace Originals (103)")
task:close()
t.assertEqual(restartApp.session.saved, 0)
t.assertEqual(restartApp.session.change.kind, "kept")
t.assertEqual(#replay.deleted, 0)
t.expect(not restartApp.session.pendingConversion and not restartApp:liveBatch():exists())

local backgroundApp, background = fixture()
local batch = Compression.batch(backgroundApp, liveItems)
local firstWork = background.work
firstWork.event("background")
firstWork.event("suspend")
background.prepared[1].emit({stage = "done", bytes = 200, path = "file1"})
t.assertEqual(#background.prepared, 1, "do not start another asset after the UIKit allowance runs out")
firstWork.event("foreground")
firstWork.event("resume")
firstWork.event("resume")
t.assertEqual(#background.prepared, 2)
firstWork.event("cancel")
t.expect(background.prepared[2].cancelled and not background.work)
template(batch, "Resume Live Photo Conversion")
batch.data.actions.save()
t.expect(not background.save, "an interrupted preparation cannot save a subset")
batch.data.actions.prepare()
t.assertEqual(background.prepared[3].id, "live2")
firstWork.event("cancel")
t.expect(not background.prepared[3].cancelled, "late cancellation cannot interrupt a resumed task")
for i = 2, 103 do background.prepared[i + 1].emit({stage = "done", bytes = 200, path = "file" .. i}) end
batch.data.actions.save()
local inflight = background.save
background.work.event("cancel")
local ids = {}
for i = 1, 50 do table.insert(ids, "committed" .. i) end
inflight.finish(ids)
t.expect(not background.work and not background.workSucceeded and background.save == inflight)
template(batch, "Save Remaining (53)")
batch.data.actions.save()
t.assertEqual(background.save.copies[1].id, "live51", "cancellation never repeats a committed write")
background.save.finish(nil, "unavailable")
batch:close()

local model = require("apps.photos.helpers.Compression")
do
	local text = {t = function(key) return key end, size = tostring}
	local insufficient = model.presets[1].insufficient
	local _, message, low = model.result(text, photo, 1, {stage = "error", code = "insufficientSavings"})
	t.expect(low and message == insufficient, "the code alone marks a copy that saves too little")
	_, message, low = model.result(text, photo, 1, {stage = "error", error = insufficient})
	t.expect(not low and message == insufficient, "error text is shown, never interpreted")
end
t.expect(not model.savedMatches({{id = "original"}}, {""}), "empty identifiers cannot verify a save")
t.expect(not model.savedMatches({{id = "a"}, {id = "b"}}, {"copy", "copy"}), "copies must have distinct identifiers")
t.expect(not model.comparison(app, {{item = live, bytes = 40}}), "no estimates for unmeasured originals")
t.expect(not model.comparison(app, {{item = photo, bytes = 550}}), "larger copies never show savings")

for _, path in ipairs(tempFiles) do os.remove(path) end
os.exit(t.summary() and 0 or 1)
