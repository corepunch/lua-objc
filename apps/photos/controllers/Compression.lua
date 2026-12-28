local delete = require("apps.photos.controllers.Deletion")
local Model = require("apps.photos.models.Compression")
local Compression = {}

local function prepare(app, state, item, preset, progress, complete)
    local request = {}
    state.request = request
    local cancel = app.photos.prepare(item.id, item.bytes, preset, function(event)
        if state.request ~= request then
            if event.path and event.path ~= request.path then app.photos.discard(event.path) end
            return
        end
        if event.stage == "done" or event.stage == "error" then
            state.request = nil
            local copy, message, low, larger = Model.result(app, item, preset, event)
            request.path = event.path
            if not copy and event.path then app.photos.discard(event.path) end
            complete(copy, message, low, larger)
        elseif event.stage == "loading" or event.stage == "encoding" then
            progress(event)
        end
    end, item)
    if state.request == request then request.cancel = cancel end
end

local function cancelPreparation(app, state)
    local request = state.request
    state.request = nil
    if request and request.cancel then request.cancel() end
    for _, copy in ipairs(state.copies) do app.photos.discard(copy.path) end
    state.copies = {}
end

local function cleanup(app, state)
    if state.closed then return end
    state.closed = true
    if not state.saving then cancelPreparation(app, state) end
end

local verificationTitle = "Couldn’t verify saved copies"
local verificationNote = "Check the copies in Photos. Your originals haven’t been deleted."

local function save(app, state, failureTitle, redraw)
    if state.closed or state.saving or state.saved or state.unverified or #state.copies == 0 then return end
    state.saving = true
    redraw()
    app.photos.save(state.copies, function(ids, message)
        state.saving = false
        if state.closed then return cancelPreparation(app, state) end
        if Model.savedMatches(state.copies, ids) then
            state.saved = ids
        elseif ids and #ids > 0 then
            -- A write may have succeeded. Neither repeat it nor offer deletion.
            state.unverified = true
            app:alert(app.t(verificationTitle), app.t(verificationNote))
        else
            app:alert(app.t(failureTitle), message or app.t("Couldn’t save the copy to your library."))
        end
        redraw()
    end)
end

local function previewCopy(photo, copy)
    if copy.item.video then photo.playCopy(copy.path) else photo.preview(copy.path) end
end

function Compression.detail(app, item, previewOnly)
    local t, photo = app.t, app.photos
    local state = { copies = {}, preset = 1, comparison = 0 }
    local screen = app:push(t(item.video and "Videos" or "Photos"), "Detail", function() cleanup(app, state) end)
    local actions, card, progress = {}, nil, nil
    local unavailable = not photo.available({ item.id })
    local unsupported = not previewOnly and not unavailable and not item.live and not photo.supports(item.id)
    local trash = not previewOnly and not unavailable and item.canDelete ~= false
    local normalExplanation = item.live and t(Model.stillExplanation)
        or unsupported and t("Only viewing and deletion are available for RAW, GIFs, and bursts. A standard copy won’t keep all data.")
        or t(item.video and "HEVC Copy with some loss of quality. The original will stay in Photos. May download from iCloud."
            or "HEIC Copy with some loss of quality. The original will stay in Photos. May download from iCloud.")
    local function redraw()
        if state.closed then return end
        local copy = state.copies[1]
        local showingCopy = copy and state.comparison == 1
        local saved = state.saved ~= nil and not state.unverified
        local originalBytes = item.bytes and app.size(item.bytes) or t("Size unknown")
        if previewOnly and item.bytes and app.exactSize then originalBytes = app.exactSize(item.bytes) end
        local stats = Model.comparison(app, state.copies)
        screen:toolbar(nil, trash and not card and not copy and "trash" or nil, actions.delete, t("Delete Original"))
        screen:update({
            actions = actions, t = t, unavailable = unavailable, item = item, previewOnly = previewOnly,
            size = showingCopy and app.size(copy.bytes) or originalBytes,
            height = screen:previewHeight(previewOnly and 0.75 or 0.39),
            attributes = not showingCopy and Model.details(app, item) or nil,
            stats = stats,
            result = saved and t("Copy Saved") or state.unverified and t(verificationTitle) or copy and not stats and t("Copy Ready") or state.result,
            card = card ~= nil, canPrepare = not previewOnly and not unavailable and not unsupported,
            preset = state.preset - 1, presets = Model.presets,
            copy = copy, comparison = state.comparison, showingCopy = showingCopy,
            originalReady = state.originalReady, copyReady = state.copyReady,
            originalSegment = t("Original · %1$@", originalBytes),
            copySegment = copy and t("Copy · %1$@", app.size(copy.bytes)) or nil,
            saving = state.saving, saved = saved, trash = trash,
            unverified = state.unverified,
            explanation = state.unverified and t(verificationNote) or saved and t("Copy saved to Photos. You can keep both files or delete the original.")
                or copy and t("Compare both versions. The copy will be saved without albums or edit history.")
                or normalExplanation,
        })
        if card then
            if not progress or progress:isDisposed() then progress = screen:child("detailProgress", "CompressionCard") end
            progress:update({card = card})
        else
            progress = nil
        end
    end
    function actions.poster(source, ready)
        if state.closed then return end
        local copy = state.copies[1]
        if source == item.id then
            state.originalReady = ready
        elseif copy and source == copy.path then
            state.copyReady = ready
        else
            return
        end
        redraw()
    end
    function actions.done()
        if (state.saved or state.unverified) and not state.closed then screen:closeToRoot() end
    end
    function actions.mode(index)
        if state.closed or state.saving or card or state.saved or state.unverified then return end
        for _, copy in ipairs(state.copies) do photo.discard(copy.path) end
        state.preset, state.copies, state.comparison, state.result = index + 1, {}, 0, nil
        state.copyReady = nil
        redraw()
    end
    function actions.compare(index)
        state.comparison = index
        redraw()
    end
    function actions.preview()
        local copy = state.copies[1]
        if copy and state.comparison == 1 then
            previewCopy(photo, copy)
        elseif item.video then
            photo.play(item.id)
        else
            app.ns.zoomImage(screen.refs.originalPhoto, 5)
        end
    end
    function actions.prepare()
        if state.closed or card or state.copies[1] or unsupported or previewOnly or unavailable then return end
        if item.live then
            Compression.batch(app, { item })
            return
        end
        state.result = nil
        card = Model.progress(app, item, state.preset, 1, 1, 0)
        redraw()
        screen:scrollTo("detailScroll", "compressionCard")
        prepare(app, state, item, state.preset, function(event)
            if Model.updateProgress(app, card, event) then progress:update({card = card}) end
        end, function(copy, message, low, larger)
            card = nil
            if copy then
                state.copies[1], state.comparison = copy, 1
            elseif low or larger then
                state.result = message
            else
                app:alert(t("Compression Failed"), message)
            end
            redraw()
            if copy then screen:scrollTo("detailScroll", "detailPreview") end
        end)
    end
    function actions.stop()
        if state.closed or not card then return end
        cancelPreparation(app, state)
        card, state.result, state.comparison = nil, nil, 0
        redraw()
    end
    function actions.save()
        save(app, state, "Copy Not Saved", redraw)
    end
    function actions.delete()
        if not trash or card or state.unverified or (state.copies[1] and not state.saved) then return end
        local function verified()
            if not state.saved or photo.available(state.saved) then return true end
            app:alert(t("Copy Unavailable"), t("Check it in Photos before deleting the original."))
        end
        if verified() then delete(app, screen, state, { item }, verified, screen.close) end
    end
    redraw()
    return screen
end

function Compression.batch(app, items)
    if #items == 0 then return end
    local t, photo = app.t, app.photos
    local converting, known, size = Model.selection(items)
    local media = items[1].video and "video" or "photo"
    local skippedInAdvance = 0
    for _, item in ipairs(items) do
        if (item.video and "video" or "photo") ~= media then media = "detail" end
        if not converting and (item.live or not item.bytes) then skippedInAdvance = skippedInAdvance + 1 end
    end
    local state = { copies = {}, rows = {}, preset = converting and 0 or 1, skipped = 0, low = 0, savings = 0 }
    local screen = app:push(t(converting and "Convert Live Photos" or "Compress selected"), "Batch",
        function() cleanup(app, state) end)
    local actions, card = {}, nil
    local progress
    local unavailableCopies = "Some copies are no longer available. Originals will remain in your library."
    local function verified()
        return Model.savedMatches(state.copies, state.saved) and photo.available(state.saved, converting)
    end
    local function redraw()
        if state.closed then return end
        local choosing = not converting and not card and #state.copies == 0
        local summary, detail, symbol, label, actionSymbol
        local stats = not card and Model.comparison(app, state.copies) or nil
        local finished = state.saved or state.unverified
        if state.unverified then
            summary, detail, symbol = t(verificationTitle), t(verificationNote), "exclamationmark.triangle"
        elseif state.saved then
            summary, symbol = t("Copies Saved"), "checkmark.circle.fill"
            if verified() then
                detail = t("Review the copies before deleting the originals. To keep both versions, go back to the list.")
                label = t("Delete Originals (%1$@)", #state.saved)
            else
                detail = t(unavailableCopies)
            end
        elseif not card and #state.copies > 0 then
            summary = stats and t("You can free up %1$@", stats.savings) or t("Still Photos")
            local skipped = state.skipped > 0 and " " .. t("· Skipped — %1$@", state.skipped) or ""
            detail = t("Copies ready — %1$@%2$@\nReview quality before saving. To save space, delete the originals.", #state.copies, skipped)
            symbol = "checkmark.circle.fill"
            label, actionSymbol = t("Save Copies (%1$@)", #state.copies), "square.and.arrow.down"
        elseif not card then
            symbol, actionSymbol = "photo.on.rectangle.angled", "arrow.down.right.and.arrow.up.left"
            if state.attempted then
                summary = t(converting and "Couldn’t prepare still photos" or "Couldn’t reduce")
                if converting then symbol = "exclamationmark.triangle" end
                detail = state.low > 0 and state.low == state.skipped and t("Videos must shrink by at least 10% to be saved.")
                    or t("Files skipped — %1$@. Check that the originals are available and that you have enough free space.", state.skipped)
                label = t("Try Again")
            else
                summary = known == 0 and t("Size unknown") or app.size(size)
                if known > 0 and known < #items then summary = t("Known size · %1$@", summary) end
                detail = t("Files selected — %1$@. Originals will remain in Photos.", #items)
                if skippedInAdvance > 0 then detail = detail .. "\n" .. t("Skipped — %1$@", skippedInAdvance) end
                label = t("Prepare copies")
            end
        end
        local heading
        if card then
            heading = t(converting and "Preparing still photos…" or "Originals stay until you delete them")
        elseif choosing then
            heading = t("Copy Quality")
        elseif #state.copies > 0 then
            heading = t("Open a copy to review")
        end
        local footer
        if converting and not state.saved then
            footer = t(Model.stillExplanation)
        elseif choosing then
            footer = t("HEIC and HEVC reduce file size with some loss of quality. Edit history and albums aren’t transferred. iCloud requires an internet connection.\n\nWe’ll skip Live Photos, RAW, GIFs, bursts, and files with an unknown size or no space savings.")
        end
        screen:update({
            actions = actions, t = t, card = card ~= nil, title = summary, detail = detail, symbol = symbol,
            media = media, cover = items[1].id, retry = state.attempted,
            choosing = choosing, presets = Model.presets, preset = state.preset, rows = state.rows,
            heading = heading, footer = footer, label = label, actionSymbol = actionSymbol,
            saved = state.saved ~= nil, saving = state.saving,
            unverified = state.unverified,
            stats = not finished and stats or nil,
        })
        -- Fraction changes belong to the card. The list changes only between files.
        if card then
            if not progress or progress:isDisposed() then progress = screen:child("batchProgress", "CompressionCard") end
            progress:update({card = card})
        else
            progress = nil
        end
    end
    local function appendRow(copy)
        local index = #state.rows + 1
        local original, bytes = app.size(copy.item.bytes), app.size(copy.bytes)
        local metadata = Model.details(app, copy.item)
        local percent = Model.percent(copy.item, copy.bytes)
        local action = "preview" .. index
        actions[action] = function()
            if not state.closed and not card then
                previewCopy(photo, copy)
            end
        end
        state.rows[index] = {
            id = copy.id, size = original .. " → " .. bytes, metadata = metadata,
            percent = percent > 0 and "−" .. percent .. "%" or nil,
            a11y = t("%1$@. Original · %2$@. Copy · %3$@.", metadata, original, bytes),
            action = action, symbol = copy.item.video and "video.fill" or "photo.fill",
        }
    end
    local function start()
        local index, advancing = 0, false
        local function advance()
            if advancing then return end
            advancing = true
            while not state.closed and not state.request and not state.cancelled do
                index = index + 1
                local item = items[index]
                if not item then
                    card, state.attempted = nil, true
                    redraw()
                    break
                end
                if converting or (item.bytes and not item.live and photo.supports(item.id)) then
                    card = Model.progress(app, item, state.preset, index, #items, state.savings)
                    if state.skipped > 0 then card.skipped = t("Skipped — %1$@", state.skipped) end
                    redraw()
                    prepare(app, state, item, state.preset, function(event)
                        if Model.updateProgress(app, card, event) then progress:update({card = card}) end
                    end, function(copy, _, low)
                        if copy then
                            state.copies[#state.copies + 1] = copy
                            appendRow(copy)
                            state.savings = state.savings + (item.bytes or copy.bytes) - copy.bytes
                        else
                            state.skipped = state.skipped + 1
                            if low then state.low = state.low + 1 end
                        end
                        advance()
                    end)
                else
                    state.skipped = state.skipped + 1
                end
            end
            advancing = false
        end
        state.cancelled = false
        state.skipped, state.low, state.savings, state.rows = 0, 0, 0, {}
        advance()
    end
    function actions.done()
        if not state.closed and (state.saved or state.unverified) then screen:closeToRoot() end
    end
    function actions.stop()
        if state.closed or not card then return end
        if converting then return screen:close() end
        state.cancelled = true
        cancelPreparation(app, state)
        state.rows, state.skipped, state.low, state.savings = {}, 0, 0, 0
        card, state.attempted = nil, nil
        redraw()
    end
    for index in ipairs(Model.presets) do
        actions["quality" .. (index - 1)] = function()
            if not card and not state.saving and #state.copies == 0 then
                state.preset = index
                redraw()
            end
        end
    end
    function actions.delete()
        if state.closed or state.deleting or not state.saved then return end
        local function review()
            if verified() then return true end
            app:alert(t("Review copies"), t(unavailableCopies))
            redraw()
        end
        if not review() then return end
        local originals = {}
        for index, copy in ipairs(state.copies) do originals[index] = copy.item end
        delete(app, screen, state, originals, review, screen.closeToRoot)
    end
    function actions.next()
        if state.closed or card or state.saving or state.saved or state.unverified then return end
        if #state.copies == 0 then start() else save(app, state, "Couldn’t save", redraw) end
    end
    if converting then start() else redraw() end
    return screen
end

return Compression
