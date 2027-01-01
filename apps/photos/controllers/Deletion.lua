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

-- Delete the originals of saved copies. `state` is the compression screen's:
-- its copies, their saved identifiers and the preset that made them.
function Deletion.replace(app, screen, state, redraw)
    if state.closed or state.deleting or state.saving or state.unverified
        or not state.replacement or not state.replacement.label then return end
    local copies, stills = state.copies, state.preset == 0
    if not app.photos.available(state.saved, stills) then
        state.replacement = {notice = app.t(unavailable)}
        return redraw()
    end
    local items = {}
    for index, copy in ipairs(copies) do items[index] = copy.item end
    local ids = identifiers(app, items)
    if not ids then return end
    state.deleting, state.feedback = true, nil
    redraw()
    app.photos.delete(ids, function(success, failure)
        if not state.deleting then return end
        state.deleting = false
        if success then
            state.replaced = true
            if not state.closed then screen:closeToRoot() end
            app:deleted(items, copies)
        elseif not state.closed then
            state.replacement = Deletion.review(app, state)
            state.feedback = failure or app.t("Both versions are still in Photos.")
            redraw()
        end
    end, items, state.saved, stills)
end

-- Delete files without a copy. `owner` is whoever shows them: only its
-- `closed` and `deleting` flags are used. iOS always asks before PhotoKit
-- deletes anything. Asking here as well would only repeat that question.
function Deletion.remove(app, owner, items, finished)
    if owner.closed or owner.deleting then return end
    local ids = identifiers(app, items)
    if not ids then return end
    owner.deleting = true
    app.photos.delete(ids, function(success, failure)
        if not owner.deleting then return end
        owner.deleting = false
        if success then
            if finished and not owner.closed then finished() end
            app:deleted(items)
        elseif failure and not owner.closed then
            app:alert(app.t("Deletion Failed"), failure)
        end
    end, items, nil, false)
end

return Deletion
