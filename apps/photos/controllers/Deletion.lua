return function(app, screen, state, items, verified, finished)
    local t, ids, seen, favorites = app.t, {}, {}, 0
    if state.deleting or state.saving then return end
    for _, item in ipairs(items) do
        if seen[item.id] then
            app:alert(t("Review Selection"), t("Refresh the list and select the files again."))
            return
        end
        ids[#ids + 1], seen[item.id] = item.id, true
        if item.favorite then favorites = favorites + 1 end
    end
    if #ids == 0 then return end
    local message = t("Files will be removed from all albums and devices synced with iCloud. You can recover them from Recently Deleted for 30 days.")
    if favorites > 0 then message = t("Including %1$@ from Favorites.", favorites) .. "\n\n" .. message end
    app:confirm(t("Delete %1$@ from Photos?", #ids), message, t("Delete"), function()
        if state.closed or state.deleting or state.saving or state.request or (verified and not verified()) then return end
        state.deleting = true
        app.photos.delete(ids, function(success, failure)
            state.deleting = false
            if success then
                if not state.closed then finished(screen) end
                app:deleted(items)
            elseif failure and not state.closed then
                app:alert(t("Deletion Failed"), failure)
            end
        end, items, state.saved, state.preset == 0)
    end)
end
