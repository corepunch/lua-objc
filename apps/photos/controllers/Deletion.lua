local Deletion = {}

local unavailable = "Some copies are no longer available. Originals will remain in your library."

-- Present the consequences inline, next to the explicit replacement action.
-- PhotoKit will still ask for permission to remove the originals.
function Deletion.review(app, state)
    local t, count = app.t, #state.saved
    local favorites = 0
    for _, copy in ipairs(state.copies) do
        if copy.item.canDelete == false then
            return {notice = t(count == 1 and "The original will stay in Photos." or "Originals will stay in Photos.")}
        end
        if copy.item.favorite then favorites = favorites + 1 end
    end
    if not app.photos.available(state.saved, state.preset == 0) then return {notice = t(unavailable)} end
    local notice = t(count == 1
        and "The original will move to Recently Deleted on all synced devices. You can recover it for 30 days."
        or "Originals will move to Recently Deleted on all synced devices. You can recover them for 30 days.")
    if favorites > 0 then notice = t("Including %1$@ from Favorites.", favorites) .. " " .. notice end
    return {
        label = count == 1 and t("Replace Original") or t("Replace Originals (%1$@)", count),
        progress = t(count == 1 and "Replacing Original…" or "Replacing Originals…"),
        notice = notice,
    }
end

local function remove(app, screen, state, items, ids, finished, redraw)
    if state.closed or state.deleting or state.saving or state.request then return end
    local copies = state.saved and state.copies
    state.deleting, state.feedback = true, nil
    if redraw then redraw() end
    app.photos.delete(ids, function(success, failure)
        if not state.deleting then return end
        state.deleting = false
        if success then
            state.replaced = copies ~= nil
            if not state.closed then finished(screen) end
            app:deleted(items, copies)
        elseif copies and not state.closed then
            state.replacement = Deletion.review(app, state)
            state.feedback = failure or app.t("Both versions are still in Photos.")
            redraw()
        elseif failure and not state.closed then
            app:alert(app.t("Deletion Failed"), failure)
        end
    end, items, state.saved, state.preset == 0)
end

local function identifiers(app, items)
    local ids, seen = {}, {}
    for i, item in ipairs(items) do
        if seen[item.id] then
            app:alert(app.t("Review Selection"), app.t("Refresh the list and select the files again."))
            return
        end
        ids[i], seen[item.id] = item.id, true
    end
    if #ids > 0 then return ids end
end

function Deletion.replace(app, screen, state, redraw)
    if state.closed or state.deleting or state.unverified or not state.replacement or not state.replacement.label then return end
    if not app.photos.available(state.saved, state.preset == 0) then
        state.replacement = {notice = app.t(unavailable)}
        return redraw()
    end
    local items = {}
    for index, copy in ipairs(state.copies) do items[index] = copy.item end
    local ids = identifiers(app, items)
    if ids then remove(app, screen, state, items, ids, screen.closeToRoot, redraw) end
end

-- iOS always asks before PhotoKit deletes anything. Asking here as well would
-- only repeat that question.
function Deletion.remove(app, screen, state, items, finished)
    if state.copies and #state.copies > 0 then return end
    local ids = identifiers(app, items)
    if ids then remove(app, screen, state, items, ids, finished) end
end

return Deletion
