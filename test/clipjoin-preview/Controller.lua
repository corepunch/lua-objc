-- Capture-only driver. All UI actions run on the production Clip Join controller.
local Controller = require("apps.clipjoin.Controller")
local Preview = {}
local scenes = {
    join = {"waterfall", "forest", "mountains"},
    text = {"coast", "waterfall", "forest"},
    stickers = {"mountains", "coast", "forest"},
    filters = {"forest", "waterfall", "coast"},
    trim = {"waterfall", "sunrise", "coast"},
    format = {"sample-b", "coast", "forest"},
}
local copy = {
    ["en-US"]="Weekend by the sea", ["de-DE"]="Wochenende am Meer",
    ["es-ES"]="Un finde junto al mar", ["fr-FR"]="Un week-end à la mer",
    ["it"]="Weekend al mare", ["pt-BR"]="Fim de semana na praia",
    ["ru"]="Выходные у моря", ["ja"]="海辺の週末",
    ["ko"]="바닷가의 주말", ["zh-Hans"]="海边的周末",
}
local function write(path, value)
    local f = assert(io.open(path, "w"))
    f:write(value)
    f:close()
end

function Preview.new()
    local native = require("UIKitNative")
    local scene = assert(os.getenv("CLIPJOIN_PREVIEW_SCENE"))
    local media = assert(os.getenv("CLIPJOIN_GALLERY_MEDIA"))
    local app = Controller.new({
        filters = native._videoFilters(), filterThumbnails = native._videoFilterThumbnails,
        pick = function(done)
            local paths = {}
            for _, name in ipairs(assert(scenes[scene])) do paths[#paths + 1] = media .. "/" .. name .. ".mp4" end
            native._loadVideoFiles(paths, done)
        end,
        prepare = native._prepareVideo, present = native._presentVideo,
    })
    return setmetatable({app = app, native = native, scene = scene}, {__index = Preview})
end

function Preview:createWindow()
    local app, native, scene = self.app, self.native, self.scene
    local output = assert(os.getenv("CLIPJOIN_PREVIEW_SYNC"))
    local locale = assert(os.getenv("CLIPJOIN_LOCALE"))
    local window = app:createWindow()
    local function act(name, ...)
        return assert(app.template.actions[name], "No Clip Join action: " .. name)(...)
    end
    local function waitFor(ready, thenRun, ticks)
        if ready() then thenRun(); return end
        assert((ticks or 0) < 140, "Clip Join capture not ready: " .. scene .. ": " .. tostring(app.message))
        native._timerAfter(.07, function() waitFor(ready, thenRun, (ticks or 0) + 1) end)
    end
    local function ready()
        write(output .. ".ready", locale .. "/" .. scene)
        waitFor(function()
            local f = io.open(output .. ".go", "r")
            if f then f:close(); return true end
        end, function()
            -- Objective-C zero-argument methods are bridge getters.
            local _ = app.template.refs.preview.playbackPlayer.play
            write(output .. ".playing", locale .. "/" .. scene)
        end)
    end
    local function afterPrepared(previous)
        waitFor(function()
            return app.template.refs.preview and app.preview and app.preview ~= previous
        end, function() native._timerAfter(.18, ready) end)
    end
    waitFor(function() return app.preview and app.template.refs.timeline and not app.busy end, function()
        local before = app.preview
        if scene == "text" then
            act("overlays")
            act("newOverlayText")
            act("overlayTextChanged", assert(copy[locale]))
            act("saveOverlayText")
            act("moveOverlayDown")
            assert(#app.overlayBook.items == 1)
            afterPrepared(before)
        elseif scene == "stickers" then
            act("overlays")
            act("newOverlaySticker")
            act("sticker_sparkles")
            act("moveOverlayUp")
            act("moveOverlayRight")
            act("growOverlay")
            assert(#app.overlayBook.items == 1)
            afterPrepared(before)
        elseif scene == "filters" then
            act("toggleFilters")
            act("clarendon")
            assert(app.look == "clarendon")
            afterPrepared(before)
        elseif scene == "trim" then
            act("timeline", 2)
            act("editClip")
            waitFor(function() return app.trimPreview end, function()
                act("setTrimRange", .35, app.trimming.duration - .35)
                native._timerAfter(.18, ready)
            end)
        elseif scene == "format" then
            act("formats")
            act("square")
            assert(app.pendingRatio == 1)
            afterPrepared(before)
        else
            app.template.refs.preview.position = 2.0
            native._timerAfter(.18, ready)
        end
    end)
    return window
end
return Preview
