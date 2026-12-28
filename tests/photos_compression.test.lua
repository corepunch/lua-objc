_G.__headless = true
local t = require("TestKit")
local xml = require("ui.xml")
local Compression = require("apps.photos.controllers.Compression")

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
            callback(true)
        end,
        discard = function(path) calls.discarded[#calls.discarded + 1] = path end,
        preview = function(path) calls.preview = path end,
        play = function(id) calls.played = id end,
        playCopy = function(path) calls.played = path end,
    }
    function app:push(title, template, close)
        local screen = { title = title, template = template, refs = { originalPhoto = {} } }
        calls.screen = screen
        function screen:update(data) self.data = data end
        function screen:child(ref, name)
            t.assertEqual(ref, self.template == "Detail" and "detailProgress" or "batchProgress")
            t.assertEqual(name, "CompressionCard")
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
    function app:deleted(items) calls.removed = items end
    return app, calls
end

local function template(screen, expected)
    local description = xml.describeFile("apps/photos/views/" .. screen.template .. ".etlua", screen.data)
    xml.validateActions(description)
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
calls.save.finish(nil, "full")
t.assertEqual(calls.alert[1], "Copy Not Saved", "save failures use the original alert")
screen.data.actions.save()
calls.save.finish({ "copy-id" })
t.expect(screen.data.saved, "successful save is shown separately")
screen.data.actions.delete()
t.expect(calls.confirm[2]:find("Favorites", 1, true) ~= nil, "favorites are noted before deletion")
calls.missing = "copy-id"
calls.confirm[4]()
t.assertEqual(#calls.deleted, 0, "confirm rechecks the saved copy")
calls.missing = nil
screen.data.actions.delete()
calls.confirm[4]()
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
batch.data.actions.next()
t.expect(#calls.prepared == 1 and calls.prepared[1].id == "photo", "batch skips unsupported files and prepares serially")
calls.prepared[1].emit({ stage = "done", bytes = 250, path = "photo-copy" })
t.assertEqual(calls.prepared[2].id, "video", "next batch file starts after completion")
local before = batch.data
calls.prepared[2].emit({ stage = "encoding", progress = 0.32 })
t.assertEqual(batch.progress.data.card.value, "32%")
t.assertEqual(batch.progress.data.card.skipped, "Skipped — 1")
t.assertEqual(batch.data, before, "progress updates leave the list mounted")
t.assertEqual(batch.progress.data.card.batch, "Processed 2 of 3  ·  −250 B", "batch reports processed count and savings")
t.assertEqual(batch.data.rows[1].size, "500 B → 250 B", "completed copies appear while the next file prepares")
template(batch, 'name="checkmark"')
batch.data.actions.preview1()
t.assertEqual(calls.preview, nil, "prepared rows stay non-interactive until the batch finishes")
calls.prepared[2].emit({ stage = "error", code = "insufficientSavings" })
template(batch, "Copies ready — 1 · Skipped — 2")
batch.data.actions.preview1()
t.assertEqual(calls.preview, "photo-copy", "prepared batch row opens the copy")
batch.data.actions.next()
calls.save.finish({ "photo" })
t.expect(batch.data.unverified and not batch.data.label, "a returned original ID is unverified")

local savedRequest = calls.save
batch.data.actions.next()
t.assertEqual(calls.save, savedRequest, "an ambiguous save cannot be repeated")
t.expect(not batch.data.saved and not batch.data.label)
template(batch, "Couldn’t verify saved copies")

local verifiedBatch = Compression.batch(app, { photo })
template(verifiedBatch, "Up to 2560 px")
verifiedBatch.data.actions.next()
calls.prepared[3].emit({ stage = "done", bytes = 250, path = "another-copy" })
verifiedBatch.data.actions.next()
t.assertEqual(verifiedBatch.data.stats.original, "500 B", "batch exposes original size")
t.assertEqual(verifiedBatch.data.stats.copy, "250 B", "batch exposes copy size")
t.assertEqual(verifiedBatch.data.stats.savings, "250 B", "batch exposes savings")
calls.save.finish({ "new-photo" })
template(verifiedBatch, 'action="done"')
template(verifiedBatch, 'action="delete"')
t.assertEqual(verifiedBatch.data.label, "Delete Originals (1)", "verified copies enable the batch delete action")
verifiedBatch.data.actions.delete()
t.expect(#calls.deleted == 0, "batch deletion waits for confirmation")
calls.confirm[4]()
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
single.data.actions.delete()
t.assertEqual(calls.confirm, nil, "unverified save cannot lead to deletion")
single:close()

local mixed = Compression.batch(app, {photo, video})
mixed.data.actions.next()
calls.prepared[3].emit({stage = "done", bytes = 240, path = "one"})
mixed.data.actions.stop()
t.expect(calls.prepared[4].cancelled and mixed.data.choosing and #mixed.data.rows == 0)
t.assertEqual(calls.discarded[#calls.discarded], "one")
mixed.data.actions.next()
calls.prepared[5].emit({stage = "done", bytes = 240, path = "photo-copy"})
calls.prepared[6].emit({stage = "done", bytes = 60, path = "video-copy"})
t.assertEqual(mixed.data.stats.original, "600 B")
t.assertEqual(mixed.data.stats.copy, "300 B")
t.assertEqual(mixed.data.stats.savings, "300 B")
t.assertEqual(mixed.data.stats.percent, "−50%")
mixed.data.actions.preview2()
t.assertEqual(calls.played, "video-copy")
mixed:close()
local still = Compression.batch(app, {live})
still.data.actions.stop()
t.expect(still.closed and calls.prepared[7].cancelled)
local model = require("apps.photos.models.Compression")
t.expect(not model.savedMatches({{id = "original"}}, {""}), "empty identifiers cannot verify a save")
t.expect(not model.savedMatches({{id = "a"}, {id = "b"}}, {"copy", "copy"}), "copies must have distinct identifiers")
t.expect(not model.comparison(app, {{item = live, bytes = 40}}), "no estimates for unmeasured originals")
t.expect(not model.comparison(app, {{item = photo, bytes = 550}}), "larger copies never show savings")

os.exit(t.summary() and 0 or 1)
